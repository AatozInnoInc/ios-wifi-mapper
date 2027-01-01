import ARKit
import Combine
import RealityKit
import UIKit

/// What every AR screen shares: the view, one root in world coordinates, and a step for each frame that turns flat things
/// toward the eye and moves what moves.
@MainActor
final class ARStage {
    let view: ARView
    let root = AnchorEntity(world: .zero)
    /// Nothing moves by itself: Reduce Motion is on, or a picture is being taken.
    let isStill: Bool
    /// Where the camera is, and where it points.
    private(set) var eye = SIMD3<Float>.zero
    private(set) var gaze = SIMD3<Float>(0, 0, -1)
    private(set) var time: TimeInterval = 0
    /// How strongly to glow: 1 in a lit room, less in a dark one.
    private(set) var light: Float = 1
    /// Called about ten times a second.
    var onTick: (() -> Void)?

    private struct Step {
        weak var entity: Entity?
        let run: () -> Void
    }

    private var steps: [Step] = []
    private var updates: (any Cancellable)?
    private var lastTick: TimeInterval = -1

    init(view: ARView, isStill: Bool = UIAccessibility.isReduceMotionEnabled) {
        self.view = view
        #if DEBUG
        self.isStill = isStill || ScreenshotMode.isOn
        #else
        self.isStill = isStill
        #endif
        // Everything drawn is its own light, so effects that blend objects into the room would only cost time.
        view.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disableCameraGrain, .disableGroundingShadows,
                                      .disableAREnvironmentLighting, .disablePersonOcclusion, .disableFaceMesh])
        view.scene.addAnchor(root)
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.advance(event.deltaTime)
        }
    }

    /// The camera's view, or in a picture, which has no camera, a made-up room.
    static func makeView() -> ARView {
        #if DEBUG
        if ScreenshotMode.isOn { return PictureRoom.makeView() }
        #endif
        return ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    }

    /// ARKit calls a well-lit room 1000.
    static func light(in lumens: CGFloat) -> Float { max(0.45, min(1, (Float(max(0, lumens)) / 700).squareRoot())) }

    func stop() {
        updates?.cancel()
        updates = nil
        steps = []
    }

    private func advance(_ seconds: TimeInterval) {
        time += seconds
        let camera = view.cameraTransform.matrix
        eye = [camera.columns.3.x, camera.columns.3.y, camera.columns.3.z]
        gaze = -simd_normalize(SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z))
        steps.removeAll { $0.entity?.scene == nil }
        for s in steps { s.run() }
        if time - lastTick >= 0.1 {
            lastTick = time
            if let lumens = view.session.currentFrame?.lightEstimate?.ambientIntensity { light += (Self.light(in: lumens) - light) * 0.1 }
            onTick?()
            #if DEBUG
            PictureRoom.drew()
            #endif
        }
    }

    /// Runs on every frame for as long as `entity` is in the scene. Add the entity first.
    func eachFrame(_ entity: Entity, _ run: @escaping () -> Void) {
        steps.append(Step(entity: entity, run: run))
        run()
    }

    /// Movement: `run` gets the seconds since now, on every frame, or only `rest` when nothing should move.
    func animate(_ entity: Entity, rest: Float, _ run: @escaping (Float) -> Void) {
        if isStill { return run(rest) }
        let start = time
        eachFrame(entity) { [weak self] in
            guard let self else { return }
            run(Float(self.time - start))
        }
    }

    /// Keeps a flat thing facing the eye. An upright one only turns, so that a beam stays vertical.
    func face(_ entity: Entity, upright: Bool = false) {
        eachFrame(entity) { [weak self, weak entity] in
            guard let self, let entity else { return }
            let d = self.eye - entity.position(relativeTo: nil)
            guard simd_length(d) > 0.01 else { return }
            let turn = simd_quatf(angle: atan2(d.x, d.z), axis: [0, 1, 0])
            let tilt = simd_quatf(angle: -atan2(d.y, simd_length(SIMD2(d.x, d.z))), axis: [1, 0, 0])
            entity.setOrientation(upright ? turn : turn * tilt, relativeTo: nil)
        }
    }

    /// Metres along the floor count for little when reading: a label further off is drawn larger, up to a point.
    func labelSize(at p: SIMD3<Float>) -> Float { max(1, min(2, simd_distance(p, eye) / 2.2)) }

    /// Rings that spread over the floor from `parent`, out to `radius` metres, one every `period` seconds.
    func ripple(on parent: Entity, radius: @escaping () -> Float, period: @escaping () -> Float, count: Int = 2, color: UIColor, opacity: Float = 0.8) {
        for i in 0..<count {
            let ring = Glow.disc(.wave, 1, color, 0)
            parent.addChild(ring)
            /// `way` is how much of the way out it is, from 0 to 1.
            let draw = { [weak self, weak ring] (way: Float) in
                ring?.scale = .init(repeating: max(0.01, way * radius() * 2 / 0.9))
                // Strong most of the way: only what's a few steps ahead is in view.
                ring?.setGlow(opacity * (self?.light ?? 1) * (1 - simd_smoothstep(0.55, 1, way)) * min(1, way * 6))
            }
            if isStill {
                // A third and two thirds of the way out.
                eachFrame(ring) { draw(Float(i + 1) / Float(count + 1)) }
                continue
            }
            // Its own clock, so that a change of pace doesn't make it jump.
            var phase = Float(i) / Float(count), last: Float?
            animate(ring, rest: 0) { age in
                phase += (age - (last ?? age)) / max(0.2, period() * Float(count))
                last = age
                let t = phase - phase.rounded(.down)
                draw(1 - (1 - t) * (1 - t))
            }
        }
    }
}

/// How high the floor is, from the surfaces ARKit has found.
enum FloorLevel {
    struct Surface {
        var y: Float
        /// Square metres.
        var area: Float
        enum Kind { case floor, furniture, unknown }
        var kind: Kind
    }

    static func find(in frame: ARFrame?) -> Double? {
        guard let frame else { return nil }
        let surfaces = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter { $0.alignment == .horizontal }.map { a in
            let kind: Surface.Kind = switch a.classification {
            case .floor: .floor
            case .none: .unknown
            default: .furniture
            }
            return Surface(y: a.transform.columns.3.y, area: a.planeExtent.width * a.planeExtent.height, kind: kind)
        }
        return choose(surfaces, eye: frame.camera.transform.columns.3.y).map(Double.init)
    }

    /// The largest thing ARKit calls a floor. Until there is one, the lowest surface that's too far down to be a table or
    /// a bed: with the phone held level, those are often seen first.
    static func choose(_ surfaces: [Surface], eye: Float) -> Float? {
        surfaces.filter { $0.kind == .floor && $0.y < eye - 0.5 }.max { $0.area < $1.area }?.y
            ?? surfaces.filter { $0.kind == .unknown && $0.y < eye - 1 }.map(\.y).min()
    }

    /// A phone in the hand, if ARKit can't find the floor.
    static let guess = 1.3
}
