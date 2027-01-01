import Network
import SwiftData
import SwiftUI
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

    /// The shortcut goes round while the app is open. A newer run, or leaving the app, ends it.
    func testShortcutKeepsGoingOnlyWhileWanted() async {
        let bridge = SignalBridge()
        XCTAssertEqual(bridge.pause(run: "1", isOpen: true), 3, "Nobody is looking at the signal")
        let waiting = Task { await bridge.next(timeout: .seconds(2)) }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(bridge.pause(run: "1", isOpen: true), 1, "A test is waiting for a reading")
        bridge.deliver(SignalReading(source: .measured, rssi: -61))
        _ = await waiting.value

        let screen = Task { await bridge.watch() }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(bridge.pause(run: "1", isOpen: true), 1, "A screen shows the signal")
        screen.cancel()
        await screen.value
        XCTAssertEqual(bridge.pause(run: "1", isOpen: true), 3, "That screen has gone")

        XCTAssertNotNil(bridge.pause(run: "2", isOpen: true))
        XCTAssertNil(bridge.pause(run: "1", isOpen: true), "The older run gives way")
        XCTAssertNil(bridge.pause(run: "2", isOpen: false), "The app isn't open")
    }

    #if os(iOS)
    func testTheShortcutComesWithTheApp() throws {
        let data = try Data(contentsOf: XCTUnwrap(ShortcutFile.url))
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "AEA1", "Apple's signed format")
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

final class NeighbourTableTests: XCTestCase {
    /// One routing message the way the kernel lays it out: header, IPv4 address, link address.
    private func message(ip: [UInt8], name: String = "", mac: [UInt8]) -> [UInt8] {
        let link = [UInt8(8 + name.utf8.count + mac.count), UInt8(AF_LINK), 0, 0, 6, UInt8(name.utf8.count), UInt8(mac.count), 0]
            + Array(name.utf8) + mac
        let body = [16, UInt8(AF_INET), 0, 0] + ip + [UInt8](repeating: 0, count: 8)
            + link + [UInt8](repeating: 0, count: (4 - link.count % 4) % 4)
        var header = [UInt8](repeating: 0, count: MemoryLayout<rt_msghdr>.size)
        let length = header.count + body.count
        header[0] = UInt8(length & 0xff)
        header[1] = UInt8(length >> 8)
        return header + body
    }

    func testReadsAddresses() {
        let bytes = message(ip: [192, 168, 1, 20], mac: [2, 0, 0, 0x12, 0x34, 0x56])
            + message(ip: [192, 168, 1, 21], name: "en0", mac: [2, 0, 0, 0x12, 0x34, 0x57])
        XCTAssertEqual(NeighbourTable.parse(bytes).mapValues(\.description),
                       ["192.168.1.20": "02:00:00:12:34:56", "192.168.1.21": "02:00:00:12:34:57"])
    }

    func testSkipsWithheldIncompleteAndGroupAddresses() {
        let bytes = message(ip: [192, 168, 1, 20], mac: [0, 0, 0, 0, 0, 0]) + message(ip: [192, 168, 1, 21], mac: [])
            + message(ip: [224, 0, 0, 251], mac: [1, 0, 0x5e, 0, 0, 0xfb])
        XCTAssertEqual(NeighbourTable.parse(bytes), [:])
    }

    func testSurvivesCutOffData() {
        let bytes = message(ip: [192, 168, 1, 20], mac: [2, 0, 0, 0x12, 0x34, 0x56])
        for length in 0..<bytes.count { XCTAssertEqual(NeighbourTable.parse(Array(bytes.prefix(length))), [:]) }
        XCTAssertEqual(NeighbourTable.parse(bytes + [0, 0, 0, 0]).count, 1)
    }
}
#endif

final class LocatedDevicesTests: XCTestCase {
    func testMarksBelongToOneNetwork() throws {
        let suite = "LocatedDevicesTests"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }
        DeviceScanner.saveLocated(["192.168.1.20"], on: "Maple House", in: store)
        XCTAssertEqual(DeviceScanner.savedLocated(on: "Maple House", in: store), ["192.168.1.20"])
        XCTAssertEqual(DeviceScanner.savedLocated(on: "Oak Cottage", in: store), [])
        DeviceScanner.saveLocated([], on: "Maple House", in: store)
        XCTAssertEqual(DeviceScanner.savedLocated(on: "Maple House", in: store), [])
    }
}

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

final class ThemeTests: XCTestCase {
    /// WCAG contrast: 4.5 for text, 3 for large text, lines and shapes.
    func testEveryThemeCanBeRead() {
        for theme in DarkTheme.all {
            let p = theme.palette, name = theme.name
            func check(_ front: Color, on back: Color, _ least: Double, _ what: String) {
                let c = contrast(front, back)
                XCTAssertGreaterThanOrEqual(c, least, "\(name): \(what) is \(c)")
            }
            if let page = p.page, let row = p.row, let accent = p.accent {
                for back in [page, row] {
                    check(.white, on: back, 7, "text")
                    check(accent, on: back, 4.5, "tappable text")
                    check(secondary(on: back), on: back, 4.5, "captions")
                }
            }
            if let text = p.buttonText { check(text, on: p.button, 4.5, "button text") }
            check(p.plan.text, on: p.plan.room, 4.5, "room names")
            check(p.plan.wall, on: p.plan.room, 3, "walls")
            for back in [p.find.top, p.find.bottom] {
                for color in [p.find.cool, p.find.mild, p.find.warm, p.find.hot] { check(color, on: back, 3, "the Find meter") }
            }
            check(p.find.buttonText, on: p.find.warm, 3, "the Find button")
        }
    }

    func testEveryThemeHasItsOwnID() {
        XCTAssertEqual(Set(DarkTheme.all.map(\.id)).count, DarkTheme.all.count)
        XCTAssertEqual(DarkTheme.withID("jade").name, "Jade")
        XCTAssertEqual(DarkTheme.withID("gone"), .standard)
    }

    /// Apple's secondary label in dark mode, which lets 40% of what's behind it through.
    private func secondary(on back: Color) -> Color {
        let b = back.resolve(in: EnvironmentValues())
        func over(_ front: Double, _ back: Float) -> Double { front / 255 * 0.6 + Double(back) * 0.4 }
        return Color(red: over(235, b.red), green: over(235, b.green), blue: over(245, b.blue))
    }

    private func contrast(_ a: Color, _ b: Color) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func luminance(_ color: Color) -> Double {
        let c = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
    }
}
