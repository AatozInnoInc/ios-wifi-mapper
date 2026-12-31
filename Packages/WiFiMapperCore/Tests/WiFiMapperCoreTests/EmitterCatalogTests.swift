import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct EmitterCatalogTests {
    private let start = Date(timeIntervalSince1970: 0)

    private func hear(_ catalog: inout EmitterCatalog, _ e: Emitter, _ rssi: Int?, after: TimeInterval = 0, channel: Int? = nil) {
        catalog.record(e, EmitterObservation(emitterID: e.id, rssi: rssi, timestamp: start + after, channel: channel))
    }

    @Test func keepsWhatEarlierAdvertisementsSaid() throws {
        var c = EmitterCatalog()
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "a", name: "Bridge-3456", serviceUUIDs: ["180A"]), -60, channel: 37)
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "a", manufacturerData: Data([0x0D, 0]), serviceUUIDs: ["180F"]), -60, after: 1)
        let e = try #require(c.heard["bluetoothLE|a"])
        #expect(e.emitter.name == "Bridge-3456")
        #expect(e.emitter.bluetoothCompanyID == 13)
        #expect(e.emitter.serviceUUIDs == ["180A", "180F"])
        #expect(e.channel == 37)
        #expect(e.lastSeen == start + 1)
        #expect(e.firstSeen == start)
    }

    @Test func ignoresMissingReadings() throws {
        var c = EmitterCatalog()
        let e = Emitter(kind: .bluetoothLE, platformID: "a")
        hear(&c, e, 127)
        #expect(try #require(c.heard[e.id]).level == nil)
        hear(&c, e, -70, after: 1)
        #expect(try #require(c.heard[e.id]).level == -70)
    }

    @Test func forgetsQuietRadiosButNotNetworkDevices() {
        var c = EmitterCatalog()
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "old"), -60)
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "new"), -60, after: 100)
        hear(&c, Emitter(kind: .networkHost, platformID: "192.168.1.20"), nil)
        c.forget(quietSince: start + 60)
        #expect(Set(c.heard.keys) == ["bluetoothLE|new", "networkHost|192.168.1.20"])
    }

    @Test func listsLoudestFirstWithoutFlickering() {
        var c = EmitterCatalog()
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "1", name: "B"), -61)
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "2", name: "A"), -62)
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "3"), -59)
        hear(&c, Emitter(kind: .bluetoothLE, platformID: "4", name: "Z"), -40)
        hear(&c, Emitter(kind: .wifiAccessPoint, platformID: "5", name: "Wi-Fi"), -30)
        #expect(c.list([.bluetoothLE]).map(\.emitter.platformID) == ["4", "2", "1", "3"])
    }

    @Test func noticesDevicesLeavingAndReturning() {
        var p = PresenceTracker(missesBeforeOffline: 2)
        #expect(p.record("tv", answered: false) == nil) // Never seen.
        #expect(p.record("tv", answered: true) == nil)
        #expect(p.record("tv", answered: false) == nil)
        #expect(p.record("tv", answered: true) == nil) // One miss is nothing.
        #expect(p.record("tv", answered: false) == nil)
        #expect(p.record("tv", answered: false) == .wentOffline("tv"))
        #expect(p.record("tv", answered: false) == nil) // Said once.
        #expect(p.isOffline("tv"))
        #expect(p.record("tv", answered: true) == .cameBack("tv"))
        #expect(!p.isOffline("tv"))
    }
}
