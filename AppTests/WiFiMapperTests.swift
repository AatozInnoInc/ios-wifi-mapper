import Network
import SwiftData
import WiFiMapperCore
import XCTest
@testable import WiFiMapper

@MainActor
final class PersistenceTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: ProjectRecord.self, FloorRecord.self, SurveyRecord.self, configurations: config)
        return ModelContext(container)
    }

    func testPlanAndSamplesRoundTrip() throws {
        let context = try makeContext()
        let project = ProjectRecord(name: "Home")
        context.insert(project)
        let floor = FloorRecord(name: "Ground")
        floor.project = project
        context.insert(floor)
        floor.plan = FloorPlan.traced(outline: [[0, 0], [5, 0], [5, 4], [0, 4]])
        floor.accessPoints = [AccessPoint(name: "Router", position: [1, 1, 1], bssids: ["AA:BB:CC:DD:EE:FF"])]
        let survey = SurveyRecord(name: "Survey")
        survey.floor = floor
        context.insert(survey)
        survey.samples = [SurveySample(position: [1, 1.2, 1], signal: SignalReading(source: .measured, rssi: -60))]
        try context.save()

        XCTAssertEqual(floor.plan.walls.count, 4)
        XCTAssertEqual(floor.planKind, .traced)
        XCTAssertEqual(floor.accessPoints.first?.bssids, ["aa:bb:cc:dd:ee:ff"])
        XCTAssertEqual(survey.samples.first?.signal?.rssi, -60)
        XCTAssertEqual(project.archive.floors.first?.surveys.first?.samples.count, 1)
    }

    func testArchiveImportCreatesFreshRecords() throws {
        let context = try makeContext()
        let archive = ProjectArchive(name: "Office", floors: [
            FloorArchive(name: "L1", plan: FloorPlan.traced(outline: [[0, 0], [3, 0], [3, 3]]),
                         surveys: [SurveyArchive(name: "Before", samples: [SurveySample(position: [1, 1, 1])])]),
        ])
        let p = ProjectRecord.importArchive(archive, into: context)
        try context.save()
        XCTAssertNotEqual(p.id, archive.id)
        XCTAssertEqual(p.floors.count, 1)
        XCTAssertEqual(p.floors.first?.surveys.first?.samples.count, 1)
    }
}

@MainActor
final class SignalBridgeTests: XCTestCase {
    func testDeliveryWakesWaiter() async {
        let bridge = SignalBridge.shared
        async let next = bridge.next(timeout: .seconds(2))
        try? await Task.sleep(for: .milliseconds(50))
        bridge.deliver(SignalReading(source: .measured, rssi: -58))
        let r = await next
        XCTAssertEqual(r?.rssi, -58)
        XCTAssertEqual(bridge.fresh(within: 5)?.rssi, -58)
    }

    func testTimeoutReturnsNil() async {
        let r = await SignalBridge.shared.next(timeout: .milliseconds(50))
        XCTAssertNil(r)
    }

    #if os(iOS)
    func testShortcutURL() throws {
        let url = try XCTUnwrap(ShortcutRunner.runURL(name: "Glowfield Reading"))
        let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.scheme, "shortcuts")
        XCTAssertEqual(c.host, "x-callback-url")
        XCTAssertEqual(c.queryItems?.first { $0.name == "name" }?.value, "Glowfield Reading")
        XCTAssertEqual(c.queryItems?.first { $0.name == "x-success" }?.value, "glowfield://shortcut-done")
    }
    #endif
}

#if os(macOS)
final class MacSignalTests: XCTestCase {
    func testMiddleReadingIsAWholeOne() {
        let readings = [-60, -48, -71, -59, -58].enumerated().map { i, dBm in
            SignalReading(source: .measured, rssi: dBm, channel: i)
        }
        XCTAssertEqual(MacSignal.middle(readings), readings[3])
        XCTAssertNil(MacSignal.middle([]))
    }

    func testStandards() {
        XCTAssertEqual(MacSignal.standard(6), "802.11ax")
        XCTAssertNil(MacSignal.standard(0))
    }
}
#endif

final class NetworkMathTests: XCTestCase {
    func testRouterAddressDropsTheInterface() throws {
        let port = NWEndpoint.Port(rawValue: 0)!
        XCTAssertEqual(NetworkMonitor.ipv4(.hostPort(host: "192.168.1.1%lo0", port: port)), "192.168.1.1")
        XCTAssertEqual(NetworkMonitor.ipv4(.hostPort(host: "10.0.0.1", port: port)), "10.0.0.1")
        XCTAssertNil(NetworkMonitor.ipv4(.hostPort(host: "fe80::1", port: port)))
    }

    func testGatewayGuess() {
        XCTAssertEqual(WiFiAddress(ip: "192.168.1.57", netmask: "255.255.255.0").gatewayGuess, "192.168.1.1")
        XCTAssertEqual(WiFiAddress(ip: "10.0.5.9", netmask: "255.255.0.0").gatewayGuess, "10.0.0.1")
        XCTAssertNil(WiFiAddress(ip: "nonsense", netmask: "255.255.255.0").gatewayGuess)
    }

    func testSubnetHostsCappedAtSlash24() {
        let hosts = WiFiAddress(ip: "10.0.5.9", netmask: "255.255.0.0").subnetHosts
        XCTAssertEqual(hosts.count, 254)
        XCTAssertEqual(hosts.first, "10.0.5.1")
        XCTAssertEqual(hosts.last, "10.0.5.254")
    }
}

final class HeatmapImageTests: XCTestCase {
    func testImageMatchesGrid() throws {
        let grid = HeatmapGrid<Double>(origin: .zero, cellSize: 0.5, columns: 3, rows: 2, values: [-50, -60, nil, -70, -80, -90])
        let img = try XCTUnwrap(HeatmapImage.make(grid, metric: .rssi))
        XCTAssertEqual(img.width, 3)
        XCTAssertEqual(img.height, 2)
    }

    func testRejectsMismatchedBuffer() {
        XCTAssertNil(HeatmapImage.cgImage([0, 0, 0], width: 1, height: 1))
    }
}
