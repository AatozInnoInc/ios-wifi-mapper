import ARKit
import RealityKit
import RoomPlan
import UIKit
import WiFiMapperCore

/// Everything drawn into the AR view, under one world-anchored root.
@MainActor
final class ARSceneRenderer {
    private let root = AnchorEntity(world: .zero)
    private let wallsRoot = Entity()
    private let samplesRoot = Entity()
    private let heatRoot = Entity()
    private let apRoot = Entity()
    private let traceRoot = Entity()
    private var wallEntities: [UUID: (entity: ModelEntity, dims: simd_float3)] = [:]

    init(arView: ARView) {
        for e in [wallsRoot, heatRoot, samplesRoot, apRoot, traceRoot] { root.addChild(e) }
        arView.scene.addAnchor(root)
    }

    private static func material(_ color: UIColor, opacity: Float) -> UnlitMaterial {
        var m = UnlitMaterial(color: color)
        if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return m
    }

    static func uiColor(_ c: RGBA) -> UIColor {
        UIColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: CGFloat(c.a) / 255)
    }

    // MARK: Live blueprint while scanning

    /// Draws RoomPlan's current walls, doors and windows as translucent panels: the blueprint being
    /// built in place. Entities are reused and only re-meshed when a surface's size changes.
    func showLiveRoom(_ room: CapturedRoom) {
        var seen = Set<UUID>()
        let groups: [([CapturedRoom.Surface], UIColor, Float)] = [
            (room.walls, UIColor(red: 0.85, green: 0.92, blue: 1, alpha: 1), 0.28),
            (room.doors, UIColor.systemGreen, 0.5),
            (room.windows, UIColor.systemCyan, 0.5),
            (room.openings, UIColor.systemYellow, 0.35),
        ]
        for (surfaces, color, opacity) in groups {
            for s in surfaces {
                seen.insert(s.identifier)
                let dims = s.dimensions
                let entity: ModelEntity
                if let existing = wallEntities[s.identifier], simd_distance(existing.dims, dims) < 0.01 {
                    entity = existing.entity
                } else {
                    wallEntities[s.identifier]?.entity.removeFromParent()
                    entity = ModelEntity(mesh: .generateBox(width: max(dims.x, 0.01), height: max(dims.y, 0.01), depth: 0.015),
                                         materials: [Self.material(color, opacity: opacity)])
                    wallsRoot.addChild(entity)
                    wallEntities[s.identifier] = (entity, dims)
                }
                entity.transform = Transform(matrix: s.transform)
            }
        }
        for (id, e) in wallEntities where !seen.contains(id) {
            e.entity.removeFromParent()
            wallEntities.removeValue(forKey: id)
        }
    }

    func clearLiveRoom() {
        wallsRoot.children.removeAll()
        wallEntities.removeAll()
    }

    /// After scanning, draws the finished plan's walls faintly so the survey has a reference.
    func showPlanWalls(_ plan: FloorPlan, floorY: Double) {
        clearLiveRoom()
        for w in plan.walls {
            let s = w.segment
            let len = Float(s.length)
            guard len > 0.05 else { continue }
            let e = ModelEntity(mesh: .generateBox(width: len, height: Float(w.height), depth: 0.01),
                                materials: [Self.material(UIColor(red: 0.85, green: 0.92, blue: 1, alpha: 1), opacity: 0.12)])
            let mid = s.midpoint
            e.position = [Float(mid.x), Float(floorY + w.height / 2), Float(mid.y)]
            // The box's X axis runs along the wall: yaw so +X maps to the wall direction on the floor.
            e.orientation = simd_quatf(angle: Float(atan2(-(s.b.y - s.a.y), s.b.x - s.a.x)), axis: [0, 1, 0])
            wallsRoot.addChild(e)
        }
    }

    // MARK: Samples

    /// A coloured ball where each test was taken, on a thin pillar down to the floor.
    func showSamples(_ samples: [SurveySample], metric: Metric, floorY: Double?) {
        samplesRoot.children.removeAll()
        for s in samples {
            let value = metric.value(of: s)
            let color: UIColor = value.map { Self.uiColor(ColorRamp.quality.color(at: metric.normalized($0))) }
                ?? (s.signal?.estimatedBars).map { Self.uiColor(ColorRamp.quality.color(at: Double($0) / 4)) }
                ?? .systemGray
            let p = SIMD3<Float>(Float(s.position.x), Float(s.position.y), Float(s.position.z))
            if s.kind == .walk {
                let dot = ModelEntity(mesh: .generateSphere(radius: 0.025), materials: [Self.material(color, opacity: 0.8)])
                dot.position = p
                samplesRoot.addChild(dot)
                continue
            }
            let ball = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [Self.material(color, opacity: 1)])
            ball.position = p
            samplesRoot.addChild(ball)
            if let floorY {
                let h = max(0.01, p.y - Float(floorY))
                let pillar = ModelEntity(mesh: .generateBox(width: 0.015, height: h, depth: 0.015),
                                         materials: [Self.material(color, opacity: 0.6)])
                pillar.position = [p.x, Float(floorY) + h / 2, p.z]
                samplesRoot.addChild(pillar)
            }
        }
    }

    // MARK: Heatmap on the floor

    /// Lays the heatmap image on the floor. Image row 0 is the plan's minimum Z, so the vertical plane's
    /// top edge (+Y) is rotated to face −Z.
    func showHeatmap(_ image: CGImage?, bounds: Rect?, floorY: Double?) {
        heatRoot.children.removeAll()
        guard let image, let bounds, let floorY,
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(texture))
        m.blending = .transparent(opacity: .init(floatLiteral: 0.65))
        let plane = ModelEntity(mesh: .generatePlane(width: Float(bounds.width), height: Float(bounds.height)), materials: [m])
        plane.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        plane.position = [Float(bounds.center.x), Float(floorY) + 0.02, Float(bounds.center.y)]
        heatRoot.addChild(plane)
    }

    // MARK: Access points

    func showAccessPoints(_ aps: [AccessPoint], ghost: PlanPoint?, ghostLabel: String = "Suggested", floorY: Double?) {
        apRoot.children.removeAll()
        for ap in aps {
            let box = ModelEntity(mesh: .generateBox(width: 0.22, height: 0.05, depth: 0.15, cornerRadius: 0.01),
                                  materials: [Self.material(ap.kind == .router ? .systemOrange : .systemPurple, opacity: 1)])
            box.position = [Float(ap.position.x), Float(ap.position.y), Float(ap.position.z)]
            apRoot.addChild(box)
            let antenna = ModelEntity(mesh: .generateBox(width: 0.008, height: 0.4, depth: 0.008),
                                      materials: [Self.material(.white, opacity: 0.9)])
            antenna.position = box.position + [0, 0.2, 0]
            apRoot.addChild(antenna)
        }
        if let ghost {
            // A translucent router standing where the optimizer suggests, about 1.2 m up.
            let y = Float((floorY ?? 0) + 1.2)
            let body = ModelEntity(mesh: .generateBox(width: 0.24, height: 0.06, depth: 0.16, cornerRadius: 0.01),
                                   materials: [Self.material(.systemGreen, opacity: 0.45)])
            body.position = [Float(ghost.x), y, Float(ghost.y)]
            apRoot.addChild(body)
            let beam = ModelEntity(mesh: .generateBox(width: 0.02, height: max(0.05, y - Float(floorY ?? 0)), depth: 0.02),
                                   materials: [Self.material(.systemGreen, opacity: 0.35)])
            beam.position = [Float(ghost.x), (y + Float(floorY ?? 0)) / 2, Float(ghost.y)]
            apRoot.addChild(beam)
            // generateCylinder needs iOS 18; a fully rounded horizontal plane makes the floor disc.
            let ring = ModelEntity(mesh: .generatePlane(width: 0.7, depth: 0.7, cornerRadius: 0.35),
                                   materials: [Self.material(.systemGreen, opacity: 0.3)])
            ring.position = [Float(ghost.x), Float(floorY ?? 0) + 0.01, Float(ghost.y)]
            apRoot.addChild(ring)
        }
    }

    // MARK: Tracing (no LiDAR)

    func showTrace(_ points: [SIMD3<Float>], closed: Bool) {
        traceRoot.children.removeAll()
        for p in points {
            let dot = ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [Self.material(.systemYellow, opacity: 1)])
            dot.position = p
            traceRoot.addChild(dot)
        }
        guard points.count >= 2 else { return }
        let pairs = Array(zip(points, points.dropFirst())) + (closed ? [(points.last!, points.first!)] : [])
        for (a, b) in pairs {
            let d = b - a
            let len = simd_length(d)
            guard len > 0.01 else { continue }
            let seg = ModelEntity(mesh: .generateBox(width: len, height: 0.01, depth: 0.01),
                                  materials: [Self.material(.systemYellow, opacity: 0.9)])
            seg.position = (a + b) / 2
            seg.orientation = simd_quatf(angle: atan2(-d.z, d.x), axis: [0, 1, 0])
            traceRoot.addChild(seg)
        }
    }
}
