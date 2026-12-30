import Foundation
@testable import WiFiMapperCore

enum Fixtures {
    /// A RoomPlan-style wall surface running from `a` to `b` on the floor.
    static func wallSurface(_ a: PlanPoint, _ b: PlanPoint, height: Double = 2.5, id: UUID = UUID()) -> ScanSurface {
        let d = b - a
        // RoomPlan walls run along their local X axis; yaw θ maps +X to plan (cos θ, −sin θ).
        let yaw = atan2(-d.y, d.x)
        let mid = (a + b) / 2
        return ScanSurface(id: id, category: .wall, transform: .yaw(yaw, translation: [mid.x, height / 2, mid.y]),
                           dimensions: [d.length, height, 0])
    }

    static func doorSurface(_ a: PlanPoint, _ b: PlanPoint, parent: UUID) -> ScanSurface {
        var s = wallSurface(a, b, height: 2.0)
        s.category = .door
        s.parentID = parent
        s.transform.c3.y = 1.0
        return s
    }

    static func floorSurface(_ corners: [PlanPoint]) -> ScanSurface {
        ScanSurface(category: .floor, transform: .identity, dimensions: [0, 0, 0],
                    polygonCorners: corners.map { WorldPoint($0.x, 0, $0.y) })
    }

    static let sharedWallID = UUID()

    /// Two 4 × 4 m bedrooms side by side (x 0–4 and 4–8, z 0–4), joined by a door in the shared wall
    /// at z 1.5–2.5. There's a TV against the left room's outer wall.
    static func twoRoomScan() -> ScanInput {
        let walls = [
            wallSurface([0, 0], [8, 0]), wallSurface([8, 0], [8, 4]),
            wallSurface([8, 4], [0, 4]), wallSurface([0, 4], [0, 0]),
            wallSurface([4, 0], [4, 4], id: sharedWallID),
        ]
        let door = doorSurface([4, 1.5], [4, 2.5], parent: sharedWallID)
        let floors = [floorSurface([[0, 0], [4, 0], [4, 4], [0, 4]]), floorSurface([[4, 0], [8, 0], [8, 4], [4, 4]])]
        let tv = ScanObject(category: "television", transform: .yaw(0, translation: [0.3, 0.8, 2]), dimensions: [1.2, 0.7, 0.1])
        return ScanInput(surfaces: walls + [door] + floors, objects: [tv],
                         sections: [ScanSection(label: "bedroom", center: [2, 0, 2]),
                                    ScanSection(label: "bedroom", center: [6, 0, 2])])
    }

    static func twoRoomPlan() -> FloorPlan { ScanProjection.project(twoRoomScan()) }

    /// A plain 10 × 6 m open-plan rectangle.
    static func rectanglePlan(width: Double = 10, depth: Double = 6) -> FloorPlan {
        FloorPlan.traced(outline: [[0, 0], [width, 0], [width, depth], [0, depth]])
    }

    static func sample(_ p: PlanPoint, rssi: Int? = nil, bssid: String? = nil, channel: Int? = nil,
                       download: Double? = nil, upload: Double? = nil, latency: Double? = nil,
                       loaded: Double? = nil, gateway: Double? = nil, gatewayJitter: Double? = nil,
                       noise: Int? = nil, height: Double = 1.2) -> SurveySample {
        let signal = rssi.map {
            SignalReading(source: .measured, rssi: $0, noise: noise, channel: channel, ssid: "Home", bssid: bssid)
        }
        let anySpeed = download ?? upload ?? latency ?? loaded ?? gateway ?? gatewayJitter
        let speed = anySpeed == nil ? nil : SpeedTestResult(
            profile: .quick, downloadMbps: download, uploadMbps: upload, latencyMs: latency, jitterMs: 2,
            loadedLatencyMs: loaded, gatewayLatencyMs: gateway, gatewayJitterMs: gatewayJitter)
        return SurveySample(position: [p.x, height, p.y], signal: signal, speed: speed)
    }

    /// Noise-free samples from `model` around an AP, on a grid across the plan.
    static func syntheticSamples(ap: PlanPoint, model: PathLossModel, plan: FloorPlan, step: Double = 1.0,
                                 bssid: String = "aa:bb:cc:dd:ee:01") -> [SurveySample] {
        PlacementOptimizer.floorPoints(plan, step: step).map { p in
            let rssi = model.predict(at: p, from: ap, plan: plan)
            var s = sample(p, rssi: Int(rssi.rounded()), bssid: bssid)
            s.signal?.rssi = Int(rssi.rounded())
            return s
        }
    }
}

extension Double {
    func isClose(to other: Double, within tol: Double) -> Bool { abs(self - other) <= tol }
}
