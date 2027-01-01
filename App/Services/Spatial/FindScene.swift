import ARKit
import RealityKit
import UIKit
import WiFiMapperCore

/// The hunt through the camera: ripples around the phone while it listens, a trail of where the signal was weak and
/// strong, and a beacon where the device probably is.
@MainActor
@Observable
final class FindScene {
    /// Which way to turn, when the beacon is out of view.
    struct Direction: Equatable {
        /// Radians to the right of where the camera points; negative is left.
        var turn: Double
        var isInView: Bool
        /// Metres along the floor.
        var distance: Double
    }

    private(set) var message: String?
    private(set) var direction: Direction?
    /// `ARStage.light`, in steps of a tenth so that the screen isn't redrawn all the time.
    private(set) var light = 1.0
    @ObservationIgnored private var stage: ARStage?
    @ObservationIgnored private var colors = ARColors(.standard)
    @ObservationIgnored private var closeness: Double?
    @ObservationIgnored private var listener: Entity?
    @ObservationIgnored private var beacon: Beacon?
    @ObservationIgnored private var trail: [Trail.Key: (spot: Entity, closeness: Double)] = [:]
    @ObservationIgnored private var floor: Float?
    /// When tracking first worked, by the stage's clock.
    @ObservationIgnored private var trackingSince: TimeInterval?
    /// How far the ripples go: to the wall or whatever else stands in the way, or they'd seem to climb it.
    @ObservationIgnored private var reach: Float = FindScene.farthest
    @ObservationIgnored private var clear = [Float](repeating: FindScene.farthest, count: 3)
    @ObservationIgnored private var ray = 0

    /// Far enough to be seen on the floor a few steps ahead.
    private static let farthest: Float = 4.5
    /// Seconds to wait for ARKit to find the floor before guessing.
    private static let patience: TimeInterval = 8

    /// The phone's position, while tracking is good enough to trust it.
    var position: WorldPoint? {
        guard let camera = stage?.view.session.currentFrame?.camera, case .normal = camera.trackingState else { return nil }
        let p = camera.transform.columns.3
        return WorldPoint(Double(p.x), Double(p.y), Double(p.z))
    }

    func start(_ colors: ARColors) -> ARView {
        let stage = ARStage(view: ARStage.makeView())
        self.stage = stage
        self.colors = colors
        #if DEBUG
        if ScreenshotMode.isOn { floor = 0 } else { run(stage.view) }
        #else
        run(stage.view)
        #endif
        stage.onTick = { [weak self] in self?.tick() }

        let listener = Entity()
        stage.root.addChild(listener)
        stage.eachFrame(listener) { [weak self, weak listener, weak stage] in
            guard let self, let stage else { return }
            listener?.position = [stage.eye.x, self.floorLevel + 0.02, stage.eye.z]
        }
        stage.ripple(on: listener, radius: { [weak self] in self?.reach ?? 1 }, period: { [weak self] in self?.pace ?? 2.4 }, count: 3, color: colors.cool, opacity: 0.9)
        self.listener = listener
        stage.root.isEnabled = isFloorKnown
        return stage.view
    }

    private func run(_ view: ARView) {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal] // To find the floor.
        view.session.run(configuration)
    }

    func stop() {
        stage?.stop()
        stage?.view.session.pause()
    }

    /// Seconds between rings: the nearer, the quicker, like the clicks.
    private var pace: Float { Float(2.4 - 1.5 * (closeness ?? 0)) }

    /// Signal strength says nothing about height, so everything stands on the floor.
    private var floorLevel: Float { floor ?? (stage?.eye.y ?? 0) - Float(FloorLevel.guess) }

    /// Nothing is drawn before, because it would hang in the air or sink.
    private var isFloorKnown: Bool {
        floor != nil || trackingSince.map { (stage?.time ?? 0) - $0 > Self.patience } ?? false
    }

    private func tick() {
        guard let stage else { return }
        if trackingSince == nil, position != nil { trackingSince = stage.time }
        updateMessage()
        if stage.root.isEnabled != isFloorKnown { stage.root.isEnabled = isFloorKnown }
        let step = (Double(stage.light) * 10).rounded() / 10
        if step != light {
            light = step
            for t in trail.values { glow(t.spot) }
        }
        lookAhead(stage)
        if let found = FloorLevel.find(in: stage.view.session.currentFrame).map(Float.init), abs(found - (floor ?? .infinity)) > 0.03 {
            floor = found
            beacon?.stand(on: found)
            for t in trail.values { t.spot.position.y = found + 0.025 }
        }
        let new = beacon.flatMap { direction(to: $0.target, stage) }
        // Small changes would redraw the arrow all the time.
        if let new, let old = direction, new.isInView == old.isInView, abs(new.turn - old.turn) < 0.04, abs(new.distance - old.distance) < 0.15 { return }
        if new != direction { direction = new }
    }

    /// Feels for walls and furniture over the floor ahead, one way at a time: left, middle and right.
    private func lookAhead(_ stage: ARStage) {
        let ahead = SIMD2(stage.gaze.x, stage.gaze.z)
        // Looking down, there's only floor in view.
        guard floor != nil, stage.view.session.currentFrame != nil, simd_length(ahead) > 0.25 else { return }
        ray = (ray + 1) % clear.count
        let angle = atan2(ahead.y, ahead.x) + Float(ray - 1) * 0.4
        let far = SIMD3(stage.eye.x + cos(angle) * Self.farthest, floorLevel, stage.eye.z + sin(angle) * Self.farthest)
        let query = ARRaycastQuery(origin: stage.eye, direction: simd_normalize(far - stage.eye), allowing: .estimatedPlane, alignment: .any)
        clear[ray] = Self.reach(from: stage.eye, hit: stage.view.session.raycast(query).first?.worldTransform.columns.3, floor: floorLevel)
        reach += (clear.min()! - reach) * 0.25
    }

    /// How far a ring can go before it meets `hit`, unless that's the floor itself.
    static func reach(from eye: SIMD3<Float>, hit: SIMD4<Float>?, floor: Float) -> Float {
        guard let hit, hit.y > floor + 0.15 else { return farthest }
        return max(0.8, min(farthest, simd_length(SIMD2(hit.x - eye.x, hit.z - eye.z))))
    }

    /// How wide the beacon is, as a share of its full size: up close it slims down, or it would fill the screen and hide the
    /// very thing it points at.
    static func beaconWidth(at distance: Float) -> Float { max(0.14, min(1, distance / 2.2)) }

    private func direction(to target: SIMD3<Float>, _ stage: ARStage) -> Direction? {
        guard var d = Self.direction(to: target, from: stage.eye, looking: stage.gaze) else { return nil }
        let width = stage.view.bounds.width
        let x = stage.view.project(target + [0, 1.2, 0])?.x
        d.isInView = d.distance < 0.5 || (abs(d.turn) < .pi / 2 && x.map { $0 > width * 0.04 && $0 < width * 0.96 } ?? false)
        return d
    }

    /// Nil while the camera points nearly straight up or down, when left and right mean nothing.
    static func direction(to target: SIMD3<Float>, from eye: SIMD3<Float>, looking gaze: SIMD3<Float>) -> Direction? {
        let ahead = SIMD2(gaze.x, gaze.z), way = SIMD2(target.x - eye.x, target.z - eye.z)
        guard simd_length(ahead) > 0.25 else { return nil }
        // Plan axes: x right and z down, so a positive angle is clockwise, to the right.
        let turn = atan2(ahead.x * way.y - ahead.y * way.x, simd_dot(ahead, way))
        return Direction(turn: Double(turn), isInView: false, distance: Double(simd_length(way)))
    }

    private func updateMessage() {
        #if DEBUG
        if ScreenshotMode.isOn { return }
        #endif
        let new: String? = switch stage?.view.session.currentFrame?.camera.trackingState {
        case .normal: isFloorKnown ? nil : "Point the phone at the floor for a moment."
        case .limited(.excessiveMotion): "Slow down."
        case .limited(.insufficientFeatures): "Too little detail here. Point at furniture or textured walls."
        default: "Move the phone slowly to start tracking."
        }
        if new != message { message = new }
    }

    // MARK: What to show

    func show(closeness: Double?) {
        self.closeness = closeness
        guard let listener else { return }
        let color = colors.heat(at: closeness ?? 0)
        for case let ring as ModelEntity in listener.children { ring.recolor(color) }
    }

    /// Where readings were taken, colored by how strong they were.
    func show(_ spots: [Trail.Spot]) {
        guard let stage else { return }
        var seen = Set<Trail.Key>()
        for s in spots {
            seen.insert(s.key)
            if let old = trail[s.key] {
                old.spot.position = [Float(s.point.x), floorLevel + 0.025, Float(s.point.y)]
                guard abs(old.closeness - s.closeness) > 0.02 else { continue }
                for case let part as ModelEntity in old.spot.children { part.recolor(colors.heat(at: s.closeness)) }
                trail[s.key] = (old.spot, s.closeness)
                continue
            }
            let spot = Entity(), color = colors.heat(at: s.closeness)
            spot.position = [Float(s.point.x), floorLevel + 0.025, Float(s.point.y)]
            spot.addChild(Glow.disc(.halo, 0.42, color, 0.9))
            let dot = Glow.disc(.ring, 0.16, color, 1)
            dot.position.y = 0.004
            spot.addChild(dot)
            glow(spot)
            stage.root.addChild(spot)
            stage.animate(spot, rest: 1) { [weak spot] t in spot?.scale = .init(repeating: max(0.01, min(1, t / 0.35))) }
            trail[s.key] = (spot, s.closeness)
        }
        for (key, old) in trail where !seen.contains(key) {
            old.spot.removeFromParent()
            trail[key] = nil
        }
    }

    private func glow(_ spot: Entity) {
        for case let part as ModelEntity in spot.children { part.setGlow(0.8 * (stage?.light ?? 1)) }
    }

    func show(_ estimate: FindEstimate?) {
        guard let stage else { return }
        guard let estimate else {
            beacon?.remove()
            beacon = nil
            direction = nil
            return
        }
        let target = SIMD3(Float(estimate.position.x), floorLevel, Float(estimate.position.y))
        if let beacon {
            beacon.move(to: target, radius: Float(estimate.uncertainty))
        } else {
            beacon = Beacon(at: target, radius: Float(estimate.uncertainty), colors, on: stage, pace: { [weak self] in self?.pace ?? 2 })
        }
        tick()
    }
}

/// Where readings were taken, one spot for each square `FindSession` averages over.
enum Trail {
    struct Key: Hashable { var x, y: Int }

    struct Spot: Equatable {
        var key: Key
        var point: PlanPoint
        /// 0 (far) to 1 (near), as on the meter.
        var closeness: Double
    }

    static func spots(_ samples: [(point: PlanPoint, rssi: Double)], cellSize: Double) -> [Spot] {
        samples.map { s in
            Spot(key: Key(x: Int((s.point.x / cellSize).rounded(.down)), y: Int((s.point.y / cellSize).rounded(.down))),
                 point: s.point, closeness: RSSIFilter.closeness(of: s.rssi))
        }
    }
}

/// A column of light where the device probably is, inside a circle as wide as the doubt about it.
@MainActor
private final class Beacon {
    private let stage: ARStage
    private let colors: ARColors
    private let pace: () -> Float
    private let base = Entity()
    private let column = Entity()
    private let pool: ModelEntity
    private var boundary: Entity?
    private let rings = Entity()
    private var radius: Float = 0
    /// Along the floor, from the eye.
    private var distance: Float = 3
    /// Where it stands, or is gliding to.
    private(set) var target: SIMD3<Float>

    init(at target: SIMD3<Float>, radius: Float, _ colors: ARColors, on stage: ARStage, pace: @escaping () -> Float) {
        (self.target, self.colors, self.stage, self.pace) = (target, colors, stage, pace)
        pool = Glow.disc(.halo, 1.2, colors.findAccent, 0.9)
        base.position = target
        stage.root.addChild(base)

        column.position.y = 1.3
        // Neon needs the dark around it, which a bright room doesn't have.
        let shade = Glow.panel(.beam, 2, 2.6, colors.card, 0.5)
        shade.position.z = -0.01
        let body = Glow.panel(.beam, 1.1, 2.6, colors.findAccent, 0.95)
        let core = Glow.panel(.beam, 0.36, 2.6, colors.hot, 0.95)
        core.position.z = 0.01
        for e in [shade, body, core] { column.addChild(e) }
        base.addChild(column)
        stage.face(column, upright: true)
        pool.position.y = 0.03
        base.addChild(pool)
        rings.position.y = 0.026
        base.addChild(rings)
        stage.eachFrame(column) { [weak self, weak shade, weak body, weak core] in
            guard let self else { return }
            let strength = self.fitToView()
            shade?.setGlow(0.5 * strength)
            body?.setGlow(0.95 * strength)
            core?.setGlow(0.95 * strength)
        }
        resize(radius)
        // They stay around the beacon, in front of whoever walks up to it.
        stage.ripple(on: rings, radius: { [weak self] in self.map { min($0.radius, max(0.35, $0.distance * 0.6)) } ?? 1 }, period: pace,
                     color: colors.hot, opacity: 0.8)
        addStars()
    }

    /// Called on every frame. Returns how strongly the column glows.
    private func fitToView() -> Float {
        let at = base.position(relativeTo: nil)
        distance = simd_length(SIMD2(at.x - stage.eye.x, at.z - stage.eye.z))
        let width = FindScene.beaconWidth(at: distance)
        if abs(column.scale.x - width) > 0.005 {
            column.scale.x = width
            pool.scale = [1.2 * max(0.3, width), 1, 1.2 * max(0.3, width)]
        }
        let strength = stage.light * (0.6 + 0.4 * simd_smoothstep(0.4, 1.5, distance))
        pool.setGlow(0.9 * strength)
        // From inside the circle it's all around, and seems to run up the furniture.
        let outside = simd_smoothstep(radius * 0.85, radius * 1.15, distance)
        for part in boundary?.children.compactMap({ $0 as? ModelEntity }) ?? [] { part.setGlow(0.85 * stage.light * outside) }
        return strength
    }

    /// A few of the icon's stars, rising slowly around the column.
    private func addStars() {
        let places: [(angle: Float, out: Float, size: Float, start: Float)] = [
            (0.4, 0.34, 0.13, 0.1), (1.9, 0.5, 0.09, 0.42), (2.9, 0.3, 0.11, 0.7), (4.1, 0.46, 0.14, 0.27), (5.3, 0.38, 0.08, 0.88), (0.0, 0.55, 0.1, 0.58),
        ]
        for (i, p) in places.enumerated() {
            let star = Glow.panel(.star, p.size, p.size, i % 2 == 0 ? colors.hot : colors.cool, 0)
            base.addChild(star)
            stage.face(star)
            stage.animate(star, rest: 0) { [weak self, weak star] t in
                let spread = max(0.35, FindScene.beaconWidth(at: self?.distance ?? 3))
                let way = (p.start + t / 7).truncatingRemainder(dividingBy: 1)
                let angle = p.angle + t * 0.25
                star?.position = [cos(angle) * p.out * spread, 0.2 + way * 2, sin(angle) * p.out * spread]
                star?.scale = [p.size * spread, p.size * spread, 1]
                let twinkle = 0.75 + 0.25 * sin(t * 3 + p.angle * 5)
                star?.setGlow(twinkle * (self?.stage.light ?? 1) * min(1, way * 6, (1 - way) * 4))
            }
        }
    }

    private func resize(_ new: Float) {
        guard abs(new - radius) > 0.05 else { return }
        radius = new
        boundary?.removeFromParent()
        let circle = Glow.circle(radius: new, width: 0.12, colors.findAccent, 0.9)
        circle.position.y = 0.022
        base.addChild(circle)
        boundary = circle
    }

    /// Glides there, so that it's clear this is the same guess getting better.
    func move(to new: SIMD3<Float>, radius: Float) {
        resize(radius)
        guard simd_distance(new, target) > 0.02 else { return }
        target = new
        if stage.isStill { base.position = new; return }
        base.move(to: Transform(translation: new), relativeTo: base.parent, duration: 0.8, timingFunction: .easeInOut)
    }

    func stand(on floor: Float) { move(to: [target.x, floor, target.z], radius: radius) }

    func remove() { base.removeFromParent() }
}
