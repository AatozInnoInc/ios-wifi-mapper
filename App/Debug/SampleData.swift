#if DEBUG
import Foundation
import WiFiMapperCore

/// A made-up house, network and set of devices for screenshots. The same on every run: readings come from the path
/// loss model plus a repeatable wobble.
enum SampleData {
    static let ssid = "Maple House"
    static let bssid = "02:00:00:12:34:56"
    static let address = WiFiAddress(ip: "192.168.1.23", netmask: "255.255.255.0")

    // MARK: House

    static let plan: FloorPlan = {
        func room(_ name: String, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Room {
            Room(name: name, polygon: Polygon([[x0, y0], [x1, y0], [x1, y1], [x0, y1]]))
        }
        func wall(_ a: PlanPoint, _ b: PlanPoint, _ material: WallMaterial = .drywall) -> Wall {
            Wall(segment: Segment(a, b), material: material)
        }
        var plan = FloorPlan(
            walls: [
                wall([0, 0], [11, 0], .brick), wall([11, 0], [11, 9], .brick),
                wall([11, 9], [0, 9], .brick), wall([0, 9], [0, 0], .brick),
                wall([6, 0], [6, 9]), wall([6, 4], [11, 4]), wall([0, 5], [6, 5]), wall([4, 5], [4, 9]),
            ],
            openings: [
                Opening(kind: .door, segment: Segment([2.5, 0], [3.4, 0])),
                Opening(kind: .opening, segment: Segment([6, 1.2], [6, 2.8])),
                Opening(kind: .door, segment: Segment([6, 4.1], [6, 4.9])),
                Opening(kind: .door, segment: Segment([1.5, 5], [2.4, 5])),
                Opening(kind: .door, segment: Segment([4.6, 5], [5.4, 5])),
                Opening(kind: .window, segment: Segment([0, 1.5], [0, 3.5])),
                Opening(kind: .window, segment: Segment([11, 1], [11, 3])),
                Opening(kind: .window, segment: Segment([11, 5.5], [11, 7.5])),
                Opening(kind: .window, segment: Segment([1, 9], [3, 9])),
            ],
            rooms: [
                room("Living room", 0, 0, 6, 5), room("Kitchen", 6, 0, 11, 4), room("Bedroom", 6, 4, 11, 9),
                room("Office", 0, 5, 4, 9), room("Bathroom", 4, 5, 6, 9),
            ])
        plan.markExteriorWalls()
        return plan
    }()

    static let router = AccessPoint(name: "Router", kind: .router, position: [0.6, 1, 1], bssids: [bssid])
    static let node = AccessPoint(name: "Bedroom node", kind: .meshNode, position: [9.8, 1, 7.6], bssids: ["02:00:00:12:34:57"])

    static let project: ProjectArchive = {
        let before = SurveyArchive(name: "Router only", createdAt: ScreenshotMode.now.addingTimeInterval(-86_400), ssid: ssid,
                                   samples: samples(from: [router], at: ScreenshotMode.now.addingTimeInterval(-86_400)))
        let after = SurveyArchive(name: "With mesh node", createdAt: ScreenshotMode.now, ssid: ssid,
                                  samples: samples(from: [router, node], at: ScreenshotMode.now))
        return ProjectArchive(name: "Maple House", createdAt: ScreenshotMode.now, subscribedDownloadMbps: 500, floors: [
            FloorArchive(name: "Ground floor", plan: plan, floorY: 0, accessPoints: [router, node], surveys: [before, after]),
        ])
    }()

    /// A reading about every metre and a half, each on whichever access point is loudest there.
    private static func samples(from aps: [AccessPoint], at start: Date) -> [SurveySample] {
        var out: [SurveySample] = []
        for y in stride(from: 0.8, to: 9, by: 1.5) {
            for x in stride(from: 0.8, to: 11, by: 1.5) {
                let p = PlanPoint(x, y)
                let i = out.count
                let heard = aps.map { ap in (ap, PathLossModel.typical.predict(at: p, from: ap.planPoint, plan: plan)) }
                guard let (ap, level) = heard.max(by: { $0.1 < $1.1 }) else { continue }
                let rssi = Int((level + wobble(i) * 3).rounded())
                let quality = min(1, max(0.04, Double(rssi + 88) / 45))
                let time = start.addingTimeInterval(Double(i) * 20)
                out.append(SurveySample(
                    timestamp: time, position: [x, 1.2, y],
                    signal: SignalReading(source: .measured, rssi: rssi, noise: -94, channel: ap.kind == .router ? 36 : 149,
                                          txRateMbps: (quality * 1200).rounded(), standard: "802.11ax", ssid: ssid,
                                          bssid: ap.bssids.first, timestamp: time),
                    speed: SpeedTestResult(profile: .quick, downloadMbps: quality * 470, uploadMbps: quality * 38,
                                           latencyMs: 14 + (1 - quality) * 30, jitterMs: 1.5 + (1 - quality) * 9,
                                           loadedLatencyMs: 32 + (1 - quality) * 70, gatewayLatencyMs: 2.5 + (1 - quality) * 14,
                                           gatewayJitterMs: 1, timestamp: time)))
            }
        }
        return out
    }

    /// Repeatable, irregular, −1 to 1.
    private static func wobble(_ i: Int) -> Double {
        let v = sin(Double(i) * 12.9898) * 43758.5453
        return (v - v.rounded(.down)) * 2 - 1
    }

    // MARK: Signal tab

    static let signalHistory: [SignalReading] = (0..<12).map { i in
        SignalReading(source: .measured, rssi: -58 + Int((wobble(i) * 7).rounded()), noise: -94, channel: 36, txRateMbps: 866,
                      standard: "802.11ax", ssid: ssid, bssid: bssid,
                      timestamp: ScreenshotMode.now.addingTimeInterval(Double(i - 11) * 30))
    }

    static let speedHistory: [SpeedTestResult] = (0..<8).map { i in
        SpeedTestResult(profile: .full, downloadMbps: 430 + wobble(i) * 55, uploadMbps: 36 + wobble(i + 3) * 5, latencyMs: 13,
                        jitterMs: 1.8, loadedLatencyMs: 41, gatewayLatencyMs: 2.9, gatewayJitterMs: 0.8, serverColo: "SJC",
                        isp: "Example Broadband", timestamp: ScreenshotMode.now.addingTimeInterval(Double(i - 7) * 3600))
    }

    static let routerRTTs: [RTTPoint] = (0..<40).map { i in
        RTTPoint(time: ScreenshotMode.now.addingTimeInterval(Double(i - 39)), ms: 3.2 + wobble(i) * 1.1)
    }

    // MARK: Devices tab

    static let hosts: [DeviceScanner.Host] = [
        .init(ip: "192.168.1.1", hostname: "router.example", port: 80, rttMs: 3),
        .init(ip: "192.168.1.20", hostname: "Living-Room-TV.example", port: 8008, rttMs: 9),
        .init(ip: "192.168.1.31", hostname: "Office-Printer.example", port: 9100, rttMs: 12),
        .init(ip: "192.168.1.44", hostname: "Kitchen-Speaker.example", port: 1400, rttMs: 7),
        .init(ip: "192.168.1.52", hostname: nil, port: 443, rttMs: 15),
    ]

    static let changes: [DeviceScanner.Change] = [
        .init(name: "Kitchen-Speaker.example", isBack: false, time: ScreenshotMode.now),
        .init(name: "Office-Printer.example", isBack: true, time: ScreenshotMode.now.addingTimeInterval(-95)),
    ]

    static let sightings: [Sighting] = bluetooth + accessPoints

    private static let bluetooth: [Sighting] = [
        Sighting(Emitter(kind: .bluetoothLE, platformID: "1", name: "Bedroom Lamp"), rssi: -48),
        Sighting(Emitter(kind: .bluetoothLE, platformID: "2", name: "Kitchen Scale", manufacturerData: Data([0x59, 0x00])), rssi: -63),
        Sighting(Emitter(kind: .bluetoothLE, platformID: "3", manufacturerData: Data([0x0D, 0x00])), rssi: -71),
        Sighting(Emitter(kind: .bluetoothLE, platformID: "4", name: "Garden Sensor"), rssi: -88),
    ]

    private static var accessPoints: [Sighting] {
        let all = [
            Sighting(Emitter(kind: .wifiAccessPoint, platformID: "5", address: HardwareAddress(bssid), name: ssid), rssi: -52, channel: 36),
            Sighting(Emitter(kind: .wifiAccessPoint, platformID: "6", address: HardwareAddress("02:00:00:12:34:57"), name: ssid), rssi: -67, channel: 149),
            Sighting(Emitter(kind: .wifiAccessPoint, platformID: "7", address: HardwareAddress("02:00:00:65:43:21"), name: "Oak Cottage"), rssi: -84, channel: 11),
        ]
        #if os(macOS)
        return all
        #else
        return [all[0]] // Only ever the one it has joined.
        #endif
    }

    /// A walk through every room, for a device in the bedroom.
    static func walk(to emitter: Emitter) -> [EmitterObservation] {
        let lamp = PlanPoint(8.6, 6.4)
        let path: [PlanPoint] = [[1.5, 1.5], [3, 3.5], [5, 2], [7.5, 2], [9.5, 1.5], [6.6, 4.8], [7.4, 8], [10, 8.2], [10.2, 5.2], [8, 5.6]]
        return path.enumerated().map { i, p in
            let distance = max(p.distance(to: lamp), 0.5)
            return EmitterObservation(emitterID: emitter.id, rssi: Int((-50 - 24 * log10(distance) + wobble(i)).rounded()),
                                      timestamp: ScreenshotMode.now.addingTimeInterval(Double(i)), position: WorldPoint(p.x, 1.2, p.y))
        }
    }

    static let services: [DeviceScanner.Service] = [
        .init(name: "Living Room TV", type: "_googlecast._tcp"),
        .init(name: "Office Printer", type: "_ipp._tcp"),
        .init(name: "Kitchen Speaker", type: "_sonos._tcp"),
    ]
}
#endif
