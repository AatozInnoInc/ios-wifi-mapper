#if DEBUG && os(iOS)
import RealityKit
import UIKit
import WiFiMapperCore

/// A simulator has no camera, so the pictures of the AR screens are taken in the sample house: plain walls, a wooden floor
/// and some furniture, seen from a fixed spot. What the app draws over the camera is drawn over it in the same way.
@MainActor
enum PictureRoom {
    private static var isHunt: Bool { ScreenshotMode.route == "arFind" }
    private static var isShown: Bool { isHunt || ScreenshotMode.route == "arSurvey" }
    /// In the bedroom for a hunt, in the living room for a survey.
    static var eye: PlanPoint { isHunt ? [6.5, 8.8] : [3.7, 4.8] }
    private static var target: PlanPoint { isHunt ? [8.9, 5.4] : [1.75, 1] }
    private static let eyeHeight: Float = 1.55
    static var heading: Double { atan2(target.y - eye.y, target.x - eye.x) }

    /// RealityKit draws a moment after the rest of the screen, and labels come a few at a time, so a picture has to wait.
    /// It counts what was drawn, not seconds: on a busy Mac, a second can pass in two frames.
    static var isReady: Bool { !isShown || steps > 20 }
    private static var steps = 0

    /// Called about ten times a second while the scene runs.
    static func drew() { steps += 1 }

    static func makeView() -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(white: 0.85, alpha: 1))
        let from = SIMD3(Float(eye.x), eyeHeight, Float(eye.y))
        let camera = PerspectiveCamera()
        // About an iPhone's main camera, upright. A very far limit, for the reason below.
        camera.camera = PerspectiveCameraComponent(near: 0.02, far: 6000, fieldOfViewInDegrees: 68)
        camera.look(at: [Float(target.x), 0.85, Float(target.y)], from: from, relativeTo: nil)
        let stand = AnchorEntity(world: .zero)
        stand.addChild(camera)
        view.scene.addAnchor(stand)

        // A camera image is behind everything that's drawn, walls and all. A room a hundred times as large around the eye
        // looks the same, and is behind everything too.
        let room = AnchorEntity(world: .zero)
        let house = Entity()
        room.addChild(house)
        build(house)
        house.scale = .init(repeating: 100)
        house.position = from - from * 100
        view.scene.addAnchor(room)
        return view
    }

    private static func build(_ house: Entity) {
        func box(_ size: SIMD3<Float>, at p: SIMD3<Float>, _ color: UIColor, turned angle: Float = 0) {
            let e = ModelEntity(mesh: .generateBox(size: size), materials: [Glow.plain(color)])
            e.position = p
            e.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
            house.addChild(e)
        }
        box([11.4, 0.1, 9.4], at: [5.5, -0.05, 4.5], UIColor(red: 0.62, green: 0.48, blue: 0.35, alpha: 1))
        for i in 0..<30 { box([11.4, 0.002, 0.012], at: [5.5, 0.001, Float(i) * 0.3 + 0.15], UIColor(red: 0.53, green: 0.4, blue: 0.29, alpha: 1)) }
        box([11.4, 0.1, 9.4], at: [5.5, 2.55, 4.5], UIColor(white: 0.93, alpha: 1))
        func along(_ s: Segment, _ height: Float, _ thickness: Float, center y: Float, _ color: UIColor) {
            box([Float(s.length) + (thickness < 0.11 ? thickness : 0), height, thickness], at: [Float(s.midpoint.x), y, Float(s.midpoint.y)], color,
                turned: Float(atan2(-(s.b.y - s.a.y), s.b.x - s.a.x)))
        }
        for w in SampleData.plan.walls {
            let isAcross = abs(w.segment.a.y - w.segment.b.y) < 0.01
            along(w.segment, 2.5, 0.1, center: 1.25, isAcross ? UIColor(red: 0.86, green: 0.83, blue: 0.77, alpha: 1) : UIColor(red: 0.77, green: 0.74, blue: 0.69, alpha: 1))
            along(w.segment, 0.1, 0.13, center: 0.05, UIColor(white: 0.95, alpha: 1))
        }
        for o in SampleData.plan.openings {
            switch o.kind {
            case .window: along(o.segment, 1.2, 0.12, center: 1.5, UIColor(red: 0.8, green: 0.91, blue: 0.99, alpha: 1))
            case .door: along(o.segment, 2, 0.12, center: 1, UIColor(red: 0.55, green: 0.42, blue: 0.32, alpha: 1))
            case .opening: along(o.segment, 2.1, 0.12, center: 1.05, UIColor(red: 0.68, green: 0.65, blue: 0.6, alpha: 1))
            }
        }
        // A sofa, a rug and a television in the living room.
        box([2, 0.42, 0.9], at: [1.9, 0.21, 0.6], UIColor(red: 0.37, green: 0.45, blue: 0.52, alpha: 1))
        box([2, 0.45, 0.22], at: [1.9, 0.62, 0.22], UIColor(red: 0.32, green: 0.4, blue: 0.47, alpha: 1))
        box([2.2, 0.012, 1.5], at: [2, 0.006, 2.2], UIColor(red: 0.74, green: 0.66, blue: 0.56, alpha: 1))
        box([0.4, 0.95, 0.35], at: [0.4, 0.47, 1], UIColor(red: 0.47, green: 0.34, blue: 0.24, alpha: 1))
        // A bed and a bedside table in the bedroom.
        box([2, 0.45, 1.6], at: [9.85, 0.22, 6.5], UIColor(red: 0.84, green: 0.84, blue: 0.88, alpha: 1))
        box([0.12, 1, 1.7], at: [10.85, 0.5, 6.5], UIColor(red: 0.47, green: 0.34, blue: 0.24, alpha: 1))
        box([0.45, 0.5, 0.45], at: [10.6, 0.25, 5.3], UIColor(red: 0.5, green: 0.37, blue: 0.27, alpha: 1))
    }
}
#endif
