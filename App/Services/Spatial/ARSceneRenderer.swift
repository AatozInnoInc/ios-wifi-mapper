import RealityKit
import RoomPlan
import UIKit
import WiFiMapperCore

/// Everything a survey draws into the AR view: the blueprint while scanning, a pin for each test, the heatmap on the floor,
/// and the routers.
@MainActor
final class ARSceneRenderer {
    private let stage: ARStage
    private let colors: ARColors
    private let wallsRoot = Entity()
    private let samplesRoot = Entity()
    private let heatRoot = Entity()
    private let gridRoot = Entity()
    private let apRoot = Entity()
    private let traceRoot = Entity()
    private var liveWalls: [UUID: (entity: Entity, dims: simd_float3)] = [:]
    private(set) var pins: [UUID: TestPin] = [:]
    private(set) var dots: [UUID: ModelEntity] = [:]
    private var pulse: Entity?
    private var heatmap: ModelEntity?
    private var routers: [AnyHashable] = []

    /// Only the nearest pins ahead are labelled, or a long survey becomes a wall of numbers.
    static let labelCount = 12
    static let labelReach: Float = 6

    init(stage: ARStage, colors: ARColors) {
        self.stage = stage
        self.colors = colors
        for e in [wallsRoot, gridRoot, heatRoot, samplesRoot, apRoot, traceRoot] { stage.root.addChild(e) }
    }

    static func uiColor(_ c: RGBA) -> UIColor {
        UIColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: CGFloat(c.a) / 255)
    }

    // MARK: Live blueprint while scanning

    /// RoomPlan's current walls, doors and windows, outlined where they stand. Entities are reused, and only rebuilt when a
    /// surface's size changes.
    func showLiveRoom(_ room: CapturedRoom) {
        var seen = Set<UUID>()
        let groups: [([CapturedRoom.Surface], UIColor, Float)] = [
            (room.walls, colors.wall, 0.16), (room.doors, colors.accent, 0.3), (room.windows, colors.window, 0.3),
            (room.openings, colors.opening, 0.2),
        ]
        for (surfaces, color, fill) in groups {
            for s in surfaces {
                seen.insert(s.identifier)
                let dims = s.dimensions
                let entity: Entity
                if let existing = liveWalls[s.identifier], simd_distance(existing.dims, dims) < 0.01 {
                    entity = existing.entity
                } else {
                    liveWalls[s.identifier]?.entity.removeFromParent()
                    entity = Self.outline(width: dims.x, height: dims.y, color, fill: fill, line: 1)
                    wallsRoot.addChild(entity)
                    liveWalls[s.identifier] = (entity, dims)
                }
                entity.transform = Transform(matrix: s.transform)
            }
        }
        for (id, wall) in liveWalls where !seen.contains(id) {
            wall.entity.removeFromParent()
            liveWalls.removeValue(forKey: id)
        }
    }

    func clearLiveRoom() {
        wallsRoot.children.removeAll()
        liveWalls.removeAll()
    }

    /// After scanning, the finished plan's walls, fainter, so the survey has a reference, and a one-metre grid on the floor.
    func showPlan(_ plan: FloorPlan, floorY: Double) {
        clearLiveRoom()
        for w in plan.walls { addPanel(w.segment, from: 0, height: w.height, floorY: floorY, colors.wall, fill: 0.05, line: 0.35) }
        for o in plan.openings {
            let color = o.kind == .window ? colors.window : o.kind == .door ? colors.accent : colors.opening
            addPanel(o.segment, from: o.sillHeight, height: o.height, floorY: floorY, color, fill: 0.08, line: 0.5)
        }
        gridRoot.children.removeAll()
        let y = Float(floorY) + 0.012
        let lines = plan.gridLines().map { (SIMD3(Float($0.a.x), y, Float($0.a.y)), SIMD3(Float($0.b.x), y, Float($0.b.y))) }
        gridRoot.addChild(Glow.tubes(lines, facing: [0, 1, 0], width: 0.035, colors.accent, 0.32))
    }

    private func addPanel(_ s: Segment, from bottom: Double, height: Double, floorY: Double, _ color: UIColor, fill: Float, line: Float) {
        guard s.length > 0.05, height > 0.05 else { return }
        let e = Self.outline(width: Float(s.length), height: Float(height), color, fill: fill, line: line)
        e.position = [Float(s.midpoint.x), Float(floorY + bottom + height / 2), Float(s.midpoint.y)]
        // The panel's X axis runs along the wall: yaw so +X maps to the wall direction on the floor.
        e.orientation = simd_quatf(angle: Float(atan2(-(s.b.y - s.a.y), s.b.x - s.a.x)), axis: [0, 1, 0])
        wallsRoot.addChild(e)
    }

    /// A glowing frame around a faint sheet, in the XY plane and centered, as RoomPlan's surfaces are.
    private static func outline(width: Float, height: Float, _ color: UIColor, fill: Float, line: Float) -> Entity {
        let (w, h) = (max(width, 0.01) / 2, max(height, 0.01) / 2)
        let corners: [SIMD3<Float>] = [[-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0]]
        let out = Entity()
        if let sheet = Glow.sheet(w * 2, h * 2, color, fill) { out.addChild(sheet) }
        out.addChild(Glow.tubes((0..<4).map { (corners[$0], corners[($0 + 1) % 4]) }, facing: [0, 0, 1], width: 0.07, color, line))
        return out
    }

    // MARK: Samples

    /// A pin where each test was taken, and a dot for each reading in walk mode. Ones already standing stay, so only a new
    /// one lands. `landing` is false for tests from an earlier visit.
    func showSamples(_ samples: [SurveySample], metric: Metric, floorY: Double?, landing: Bool) {
        let ids = Set(samples.map(\.id))
        for (id, pin) in pins where !ids.contains(id) { pin.remove(); pins[id] = nil }
        for (id, dot) in dots where !ids.contains(id) { dot.removeFromParent(); dots[id] = nil }
        for s in samples {
            let reading = metric.reading(of: s)
            let color = Self.color(of: reading) ?? colors.text
            let p = SIMD3(Float(s.position.x), Float(s.position.y), Float(s.position.z))
            if s.kind == .walk {
                if let dot = dots[s.id] {
                    dot.model?.materials = [Glow.plain(color)]
                } else {
                    let dot = Glow.ball(0.022, color)
                    dot.position = p
                    samplesRoot.addChild(dot)
                    dots[s.id] = dot
                }
                continue
            }
            let floor = Float(floorY ?? s.position.y - FloorLevel.guess)
            if let pin = pins[s.id], abs(pin.floor - floor) < 0.03 {
                pin.show(reading, color)
            } else {
                let isNew = pins[s.id] == nil
                pins[s.id]?.remove()
                pins[s.id] = TestPin(at: p, floor: floor, reading, color, colors, on: stage, under: samplesRoot, landing: landing && isNew)
            }
        }
    }

    /// Green to red in every theme.
    static func color(of reading: MetricReading) -> UIColor? {
        reading.level.map { uiColor(ColorRamp.quality.color(at: $0)) }
    }

    /// Call now and then: puts labels on the nearest pins and takes them off the others.
    func updateLabels() {
        let near = pins.values.map { (pin: $0, distance: simd_distance($0.top, stage.eye)) }
            .filter { $0.distance < Self.labelReach && simd_dot($0.pin.top - stage.eye, stage.gaze) > 0.5 * $0.distance }
            .sorted { $0.distance < $1.distance }.prefix(Self.labelCount)
        let labelled = Set(near.map { ObjectIdentifier($0.pin) })
        // Drawing a label takes a moment, so a turn of the phone that brings up a dozen spreads them out.
        var drawn = 0
        for pin in pins.values where drawn < 3 {
            if pin.setLabelled(labelled.contains(ObjectIdentifier(pin))) { drawn += 1 }
        }
    }

    /// Rings on the floor where a test is being taken. Nil when it's done.
    func showMeasuring(at p: WorldPoint?, floorY: Double?) {
        pulse?.removeFromParent()
        pulse = nil
        guard let p else { return }
        let e = Entity()
        e.position = [Float(p.x), Float(floorY ?? p.y - FloorLevel.guess) + 0.03, Float(p.z)]
        samplesRoot.addChild(e)
        e.addChild(Glow.disc(.halo, 0.9, colors.accent, 0.5))
        stage.ripple(on: e, radius: { 1.3 }, period: { 0.9 }, color: colors.accent, opacity: 1)
        pulse = e
    }

    // MARK: Heatmap on the floor

    /// Lays the heatmap image on the floor, fading from the last one to this. Image row 0 is the plan's minimum Z, so the
    /// vertical plane's top edge (+Y) is rotated to face −Z.
    func showHeatmap(_ image: CGImage?, bounds: Rect?, floorY: Double?) {
        let old = heatmap
        heatmap = nil
        if let image, let bounds, let floorY,
           let plane = Glow.picture(image, width: Float(bounds.width), height: Float(bounds.height), opacity: 0) {
            plane.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            plane.position = [Float(bounds.center.x), Float(floorY) + 0.02, Float(bounds.center.y)]
            heatRoot.addChild(plane)
            stage.animate(plane, rest: 1) { [weak plane] t in plane?.setGlow(0.62 * min(1, t / 0.6)) }
            heatmap = plane
        }
        guard let old else { return }
        if stage.isStill { return old.removeFromParent() }
        stage.animate(old, rest: 1) { [weak old] t in
            old?.setGlow(0.62 * max(0, 1 - t / 0.6))
            if t > 0.6 { old?.removeFromParent() }
        }
    }

    // MARK: Access points

    func showAccessPoints(_ aps: [AccessPoint], ghost: PlanPoint?, floorY: Double?) {
        // Called after every test, when they've seldom changed.
        let now: [AnyHashable] = aps.map { AnyHashable($0) } + [AnyHashable(ghost), AnyHashable(floorY)]
        guard now != routers else { return }
        routers = now
        apRoot.children.removeAll()
        for ap in aps {
            addRouter(at: [Float(ap.position.x), Float(ap.position.y), Float(ap.position.z)], name: ap.name,
                      floor: Float(floorY ?? ap.position.y - 1), strength: 1)
        }
        if let ghost {
            // Standing where the optimizer suggests, about 1.2 m up.
            let floor = Float(floorY ?? 0)
            addRouter(at: [Float(ghost.x), floor + 1.2, Float(ghost.y)], name: "Suggested", floor: floor, strength: 0.5)
        }
    }

    /// The icon's three arcs over a small box, lighting up one after another from the inside. A weaker one isn't there yet.
    private func addRouter(at p: SIMD3<Float>, name: String, floor: Float, strength: Float) {
        let isGhost = strength < 1
        let router = Entity()
        router.position = p
        apRoot.addChild(router)

        let box = ModelEntity(mesh: .generateBox(width: 0.2, height: 0.045, depth: 0.13, cornerRadius: 0.015), materials: [Glow.plain(colors.card)])
        if isGhost {
            var m = Glow.plain(colors.accent)
            m.blending = .transparent(opacity: .init(scale: 0.3))
            box.model?.materials = [m]
        }
        router.addChild(box)

        let sign = Entity()
        sign.position.y = 0.05
        router.addChild(sign)
        let back = Glow.panel(.halo, 0.62, 0.62, colors.card, 0.75 * strength)
        back.position = [0, 0.14, -0.01]
        sign.addChild(back)
        let isStill = stage.isStill
        for (i, (shape, color)) in [(Glow.Shape.arcSmall, colors.cool), (.arcMiddle, colors.hot), (.arcLarge, colors.warm)].enumerated() {
            let arc = Glow.panel(shape, 0.34, 0.34, color, strength)
            arc.position = [0, 0.14, 0.004 * Float(i + 1)]
            sign.addChild(arc)
            stage.animate(arc, rest: 0) { [weak arc] t in
                // Each lights up a beat after the one inside it, then they dim together.
                let beat = (t / 1.8 - Float(i) * 0.14).truncatingRemainder(dividingBy: 1)
                arc?.setGlow(strength * (isStill ? 1 : 0.45 + 0.55 * max(0, cos((beat < 0 ? beat + 1 : beat) * 2 * .pi))))
            }
        }
        if let label = ARLabel(content: .text(name), colors: colors).entity(height: 0.075) {
            sign.addChild(label)
            stage.eachFrame(label) { [weak label, weak stage] in
                guard let size = stage?.labelSize(at: p) else { return }
                label?.scale = .init(repeating: size)
                label?.position = [0, 0.33 + 0.045 * size, 0.02]
            }
        }
        stage.face(sign)

        let height = p.y - floor
        guard height > 0.05 else { return }
        let stem = Glow.panel(.line, height, 0.05, colors.accent, 0.7 * strength)
        stem.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        let turning = Entity()
        turning.position.y = -height / 2
        turning.addChild(stem)
        router.addChild(turning)
        stage.face(turning, upright: true)
        let foot = Entity()
        foot.position.y = -height + 0.03
        foot.addChild(Glow.disc(.ring, 0.55, colors.accent, 0.8 * strength))
        router.addChild(foot)
    }

    // MARK: Tracing (no LiDAR)

    func showTrace(_ points: [SIMD3<Float>], closed: Bool) {
        traceRoot.children.removeAll()
        for p in points {
            let dot = Glow.ball(0.025, colors.accent.core)
            dot.position = p
            traceRoot.addChild(dot)
            let light = Glow.disc(.halo, 0.3, colors.accent)
            light.position = p + [0, 0.012, 0]
            traceRoot.addChild(light)
        }
        guard points.count >= 2 else { return }
        let pairs = Array(zip(points, points.dropFirst())) + (closed ? [(points.last!, points.first!)] : [])
        let lines = Glow.tubes(pairs.map { ($0.0, $0.1) }, facing: [0, 1, 0], width: 0.07, colors.accent)
        lines.position.y = 0.008
        traceRoot.addChild(lines)
    }
}

/// One test: a tip in the signal's color at the height the phone was held, on a stem down to a ring on the floor.
///
/// A test is taken where the phone is, so a new pin starts out inside the camera. It waits until the phone has moved back,
/// and then lands.
@MainActor
final class TestPin {
    /// The tip's position.
    let top: SIMD3<Float>
    let floor: Float
    private let stage: ARStage
    private let colors: ARColors
    private let base = Entity()
    private let upper = Entity()
    private let sign = Entity()
    private let tip: ModelEntity
    private let light: ModelEntity
    private let ring: ModelEntity
    private var label: ModelEntity?
    private(set) var reading: MetricReading
    private var color: UIColor
    private(set) var isLabelled = false
    private var landed: TimeInterval?
    private var isFalling = false

    /// How far away the phone must be to see it: nothing closer than `near`, all of it from `clear`.
    static let near: Float = 0.3, clear: Float = 0.6

    init(at top: SIMD3<Float>, floor: Float, _ reading: MetricReading, _ color: UIColor, _ colors: ARColors, on stage: ARStage,
         under parent: Entity, landing: Bool) {
        (self.top, self.floor, self.reading, self.color, self.colors, self.stage) = (top, floor, reading, color, colors, stage)
        tip = Glow.ball(0.04, color)
        light = Glow.panel(.halo, 0.34, 0.34, color, 0.75)
        ring = Glow.panel(.ring, 0.2, 0.2, colors.accent, 1)
        base.position = [top.x, floor, top.z]
        parent.addChild(base)
        base.addChild(upper)

        let height = max(0.05, top.y - floor)
        let stem = Glow.panel(.line, height, 0.035, colors.accent, 0.9)
        stem.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        let turning = Entity()
        turning.position.y = height / 2
        turning.addChild(stem)
        upper.addChild(turning)
        sign.position.y = height
        light.position.z = -0.045
        ring.position.z = 0.002
        for e in [light, ring] { sign.addChild(e) }
        upper.addChild(sign)
        tip.position.y = height
        upper.addChild(tip)
        let foot = Glow.disc(.ring, 0.32, colors.accent, 0.9)
        foot.position.y = 0.03
        base.addChild(foot)
        stage.face(turning, upright: true)
        stage.face(sign)

        landed = landing && !stage.isStill ? nil : -10
        stage.eachFrame(upper) { [weak self] in self?.advance() }
    }

    private func advance() {
        let away = simd_distance(top, stage.eye)
        guard let landed else {
            upper.isEnabled = false
            if away > Self.clear { land() }
            return
        }
        // Too close, it would fill the screen.
        let isSeen = away > Self.near
        if upper.isEnabled != isSeen { upper.isEnabled = isSeen }
        let size = min(1, max(0.2, (away - Self.near) / (Self.clear - Self.near)))
        if abs(sign.scale.x - size) > 0.01 { sign.scale = .init(repeating: size); tip.scale = sign.scale }
        sizeLabel()
        let t = Float(stage.time - landed)
        if isFalling, t >= 0.3 {
            isFalling = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        if t < 0.9 { upper.position.y = Self.drop(t) } else if upper.position.y != 0 { upper.position.y = 0 }
    }

    private func sizeLabel() {
        guard let label, label.isEnabled else { return }
        let size = stage.labelSize(at: top)
        guard abs(label.scale.x - size) > 0.02 || label.position.y == 0 else { return }
        label.scale = .init(repeating: size)
        label.position.y = 0.12 + 0.045 * size
    }

    /// Metres above its place, `t` seconds into the fall: down in 0.3 s, then one small bounce.
    static func drop(_ t: Float) -> Float {
        if t < 0.3 { return 0.7 * (1 - (t / 0.3) * (t / 0.3)) }
        let u = (t - 0.3) / 0.3
        return u < 1 ? 0.07 * 4 * u * (1 - u) : 0
    }

    private func land() {
        landed = stage.time
        isFalling = true
        upper.isEnabled = true
        let splash = Glow.disc(.ring, 1, color, 0)
        splash.position.y = 0.035
        base.addChild(splash)
        stage.animate(splash, rest: 1) { [weak splash] age in
            let t = (age - 0.28) / 0.8
            splash?.scale = .init(repeating: max(0.01, 1.6 * min(1, t)))
            splash?.setGlow(t < 0 ? 0 : max(0, 1 - t))
            if t >= 1 { splash?.removeFromParent() }
        }
    }

    func show(_ reading: MetricReading, _ color: UIColor) {
        guard reading != self.reading || color != self.color else { return }
        (self.reading, self.color) = (reading, color)
        tip.model?.materials = [Glow.plain(color)]
        light.model?.materials = [Glow.material(.halo, color, 0.75)]
        label?.removeFromParent()
        label = nil
        if isLabelled { addLabel() }
    }

    /// True if that took drawing a label.
    func setLabelled(_ on: Bool) -> Bool {
        guard on != isLabelled else { return false }
        isLabelled = on
        label?.isEnabled = on
        guard on, label == nil else { return false }
        addLabel()
        return true
    }

    private func addLabel() {
        let content: ARLabel.Content
        switch reading {
        case .value(let text, _): content = .text(text)
        case .estimate(let bars): content = .bars(bars)
        case .missing: return
        }
        guard let made = ARLabel(content: content, colors: colors).entity(height: 0.07) else { return }
        made.position.z = 0.01
        sign.addChild(made)
        label = made
        sizeLabel() // Now, or it's drawn once at the wrong size.
    }

    func remove() { base.removeFromParent() }
}
