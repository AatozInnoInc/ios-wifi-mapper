import Foundation
import Testing
@testable import WiFiMapperCore

/// A made-up address in a Texas Instruments block, used throughout.
private let tiAddress = HardwareAddress("00:AA:FD:12:34:56")!

@Suite struct HardwareAddressTests {
    @Test(arguments: ["00AAFD123456", "00:aa:fd:12:34:56", "00-AA-FD-12-34-56", "00aa.fd12.3456",
                      "0:aa:fd:12:34:56", "  00:AA:FD:12:34:56 "])
    func parsesCommonSpellings(_ text: String) throws {
        let a = try #require(HardwareAddress(text))
        #expect(a == tiAddress)
        #expect(a.description == "00:aa:fd:12:34:56")
        #expect(a.compact == "00AAFD123456")
        #expect(a.oui == "00AAFD")
        #expect(!a.isExtended)
    }

    @Test(arguments: ["", "00AAFD12345", "00:aa:fd:12:34", "00:aa:fd:12:34:5g", "192.168.1.10", "10.0.0.1",
                      "fe80::1", "00:aa:fd:123:45:6", "living room"])
    func rejectsNonAddresses(_ text: String) {
        #expect(HardwareAddress(text) == nil)
    }

    /// Fullwidth digits, as Japanese keyboards type them, count as hex digits to Swift but can't be converted.
    @Test(arguments: ["\u{FF10}\u{FF10}:aa:fd:12:34:56", "\u{FF10}\u{FF10}AAFD123456"])
    func rejectsFullwidthDigits(_ text: String) {
        #expect(HardwareAddress(text) == nil)
    }

    @Test func parsesExtendedAddresses() throws {
        let a = try #require(HardwareAddress("00:12:4B:00:01:02:03:04"))
        #expect(a.isExtended)
        #expect(a.radioHint.contains("Thread"))
        #expect(HardwareAddress("00124B0001020304") == a)
    }

    @Test func flags() throws {
        #expect(!tiAddress.isLocallyAdministered)
        #expect(!tiAddress.isMulticast)
        // Phones' private Wi-Fi addresses set the locally administered bit (second-lowest bit of byte 0).
        #expect(try #require(HardwareAddress("DA:A1:19:12:34:56")).isLocallyAdministered)
        #expect(try #require(HardwareAddress("01:00:5E:00:00:FB")).isMulticast)
    }

    @Test func offsetsAndBlocks() throws {
        let next = try #require(HardwareAddress("00:AA:FD:12:34:57"))
        let wrap = try #require(HardwareAddress("00:AA:FD:12:35:00"))
        let other = try #require(HardwareAddress("00:0B:FD:12:34:56"))
        #expect(next.offset(from: tiAddress) == 1)
        #expect(tiAddress.offset(from: next) == -1)
        #expect(wrap.offset(from: tiAddress) == 0xAA) // carries across bytes
        #expect(other.offset(from: tiAddress) == nil)
        #expect(next.sharesBlock(with: tiAddress))
        #expect(!wrap.sharesBlock(with: tiAddress))
        #expect(tiAddress.hexSuffix(4) == "3456")
    }

    @Test func codableAsText() throws {
        let data = try JSONEncoder().encode([tiAddress])
        #expect(String(decoding: data, as: UTF8.self) == #"["00:aa:fd:12:34:56"]"#)
        #expect(try JSONDecoder().decode([HardwareAddress].self, from: data) == [tiAddress])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([HardwareAddress].self, from: Data(#"["nope"]"#.utf8)) }
    }

    @Test func bssidNormalizeAcceptsCompactForm() {
        #expect(BSSID.normalize("00AAFD123456") == "00:aa:fd:12:34:56")
        #expect(BSSID.normalize("A:1B:2C:3D:4E:5F") == "0a:1b:2c:3d:4e:5f")
        #expect(BSSID.normalize("Not An Address") == "not an address")
    }

    @Test func details() {
        let d = tiAddress.details()
        #expect(d.maker == "Texas Instruments")
        #expect(!d.isLocallyAdministered)
        #expect(HardwareAddress("DA:A1:19:12:34:56")!.details().maker == nil)
    }
}

@Suite struct RegistryTests {
    @Test func bundledRegistriesLoad() {
        #expect(OUIRegistry.shared.count > 20_000)
        #expect(BluetoothCompanyRegistry.shared.count > 2_000)
        #expect(OUIRegistry.shared.maker(for: tiAddress) == "Texas Instruments")
        #expect(BluetoothCompanyRegistry.shared.name(for: 0x000D) == "Texas Instruments Inc.")
        #expect(BluetoothCompanyRegistry.shared.name(for: 0x004C) == "Apple, Inc.")
    }

    @Test func parsingSkipsMalformedLines() {
        let ouis = OUIRegistry(tsv: "00AAFD\tTexas Instruments\nnot a line\nGGGGGG\tBad\n0011\tShort\n\nACDE48\t \n")
        #expect(ouis.count == 1)
        let companies = BluetoothCompanyRegistry(tsv: "000D\tTexas Instruments Inc.\n0x4C\tApple\n")
        #expect(companies.count == 1)
    }

    @Test func makerNamesMatchAcrossRegistries() {
        #expect(MakerName.same("Texas Instruments", "Texas Instruments Inc."))
        #expect(MakerName.same("Apple, Inc.", "Apple Inc"))
        #expect(MakerName.same("Intel Corporate", "Intel Corporation"))
        #expect(MakerName.same("Samsung Electronics Co.,Ltd", "Samsung Electronics Co. Ltd."))
        #expect(!MakerName.same("LG Electronics", "LG Innotek"))
        #expect(!MakerName.same("Private", "Private"))
        #expect(!MakerName.same("Inc.", "Texas Instruments"))
    }
}

@Suite struct MatcherTests {
    private func ble(_ id: String, name: String? = nil, data: [UInt8]? = nil) -> Emitter {
        Emitter(kind: .bluetoothLE, platformID: id, name: name, manufacturerData: data.map { Data($0) })
    }

    @Test func ranksByStrengthOfEvidence() throws {
        let exact = Emitter(kind: .wifiAccessPoint, platformID: "ap", address: tiAddress, name: "Upstairs")
        let sibling = Emitter(kind: .bluetoothClassic, platformID: "bt", address: HardwareAddress("00:AA:FD:12:34:57"))
        // TI's Bluetooth company ID (0x000D), then the address little-endian.
        let inAdvert = ble("adv", data: [0x0D, 0x00, 0x56, 0x34, 0x12, 0xFD, 0xAA, 0x00])
        let block = Emitter(kind: .networkHost, platformID: "192.168.1.40", address: HardwareAddress("00:AA:FD:12:34:F0"))
        let digits = ble("named", name: "Bridge-3456")
        let maker = ble("ti", data: [0x0D, 0x00, 0x01])
        let unrelated = ble("apple", name: "Headphones", data: [0x4C, 0x00, 0x10])

        let ranked = EmitterMatcher.rank(FindTarget(address: tiAddress),
                                         among: [unrelated, maker, digits, block, inAdvert, sibling, exact],
                                         rssi: [sibling.id: -50, inAdvert.id: -60])
        #expect(ranked.map(\.emitter.platformID) == ["ap", "bt", "adv", "192.168.1.40", "named", "ti"])
        #expect(ranked[0].confidence == .certain)
        #expect(ranked[0].reasons == [.sameAddress, .sameMaker("Texas Instruments")])
        #expect(ranked[1].reasons.first == .neighbouringAddress(offset: 1))
        #expect(ranked[2].reasons.contains(.addressInAdvertisement))
        #expect(ranked[3].reasons.first == .sameAddressBlock)
        #expect(ranked[4].reasons == [.nameHasAddressDigits("3456")])
        #expect(ranked[4].confidence == .likely)
        #expect(ranked[5].confidence == .possible)
    }

    @Test func randomizedTargetNamesNoMaker() throws {
        let target = try #require(HardwareAddress("DA:AA:FD:12:34:56"))
        let maker = ble("ti", data: [0x0D, 0x00, 0x01])
        #expect(EmitterMatcher.rank(FindTarget(address: target), among: [maker]).isEmpty)
    }

    @Test func queryParsesAddressOrName() {
        #expect(FindTarget(query: " 00aafd123456 ") == FindTarget(address: tiAddress))
        #expect(FindTarget(query: "extender") == FindTarget(name: "extender"))
        #expect(FindTarget(query: "  ") == FindTarget())

        let extender = Emitter(kind: .wifiAccessPoint, platformID: "x", name: "TP-Link_Extender")
        let ranked = EmitterMatcher.rank(FindTarget(query: "EXTENDER"), among: [extender, ble("y", name: "Kettle")])
        #expect(ranked.map(\.emitter.platformID) == ["x"])
        #expect(ranked[0].reasons == [.nameMatches])
    }

    @Test func companyIDIsLittleEndian() {
        #expect(ble("a", data: [0x4C, 0x00]).bluetoothCompanyID == 0x004C)
        #expect(ble("b", data: [0x4C]).bluetoothCompanyID == nil)
        #expect(ble("c", data: [0x4C, 0x00]).maker() == "Apple, Inc.")
    }
}

@Suite struct RSSIFilterTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func run(_ values: [Double], every dt: Double = 0.5) -> RSSIFilter {
        var f = RSSIFilter()
        for (i, v) in values.enumerated() { f.add(v, at: t0.addingTimeInterval(Double(i) * dt)) }
        return f
    }

    @Test func trends() {
        #expect(run(stride(from: -85.0, through: -60, by: 2.5).map { $0 }).trend == .warmer)
        #expect(run(stride(from: -60.0, through: -85, by: -2.5).map { $0 }).trend == .colder)
        #expect(run([-70, -72, -69, -71, -70, -68, -71, -70, -72, -69]).trend == .steady)
        #expect(run([-70, -60]).trend == .steady) // too little history
    }

    @Test func loneSpikeIsIgnoredButARealJumpIsKept() throws {
        var f = run([-70, -70, -70, -70])
        f.add(-30, at: t0.addingTimeInterval(3))
        #expect(try #require(f.value).isClose(to: -70, within: 0.01))
        f.add(-70, at: t0.addingTimeInterval(3.5))
        f.add(-40, at: t0.addingTimeInterval(4))
        f.add(-42, at: t0.addingTimeInterval(4.5))
        #expect(try #require(f.value).isClose(to: -41, within: 0.01))
    }

    @Test func closeness() {
        #expect(RSSIFilter().closeness == nil)
        #expect(run([-95]).closeness == 0)
        #expect(run([-35]).closeness == 1)
        #expect(run([-20]).closeness == 1)
        #expect(run([-65]).closeness == 0.5)
        #expect(RSSIFilter.closeness(of: -65) == 0.5)
    }
}

@Suite struct FindSessionTests {
    /// Deterministic noise in ±amplitude dB.
    private struct Noise {
        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        mutating func next(_ amplitude: Double) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    @Test func locatesAnEmitterFromAWalk() throws {
        let emitter = PlanPoint(4.6, 2.3)
        let truth = PathLossModel(p0: -59, exponent: 2.2, wallLossDB: 0)
        var noise = Noise()
        // Walk the edge of an 8 × 6 m room, then across the middle, reading every 0.25 m.
        var path: [PlanPoint] = []
        let corners = [PlanPoint(0, 0), PlanPoint(8, 0), PlanPoint(8, 6), PlanPoint(0, 6), PlanPoint(0, 3), PlanPoint(8, 3)]
        for (a, b) in zip(corners, corners.dropFirst()) {
            let steps = Int((a.distance(to: b) / 0.25).rounded())
            for i in 0..<steps { path.append(a + (b - a) * (Double(i) / Double(steps))) }
        }

        var session = FindSession(target: FindTarget(address: tiAddress), emitterID: "ble|x")
        let start = Date(timeIntervalSince1970: 0)
        for (i, p) in path.enumerated() {
            let rssi = truth.predict(distance: p.distance(to: emitter), wallUnits: 0) + noise.next(4)
            session.record(EmitterObservation(emitterID: "ble|x", rssi: Int(rssi.rounded()),
                                              timestamp: start.addingTimeInterval(Double(i) * 0.25),
                                              position: WorldPoint(p.x, 1.2, p.y)))
        }
        // Readings of other emitters, or without a signal, are ignored.
        #expect(session.record(EmitterObservation(emitterID: "ble|other", rssi: -30)) == nil)
        #expect(session.record(EmitterObservation(emitterID: "ble|x", rssi: nil)) == nil)

        let estimate = try #require(session.estimate())
        #expect(estimate.position.distance(to: emitter) < 1)
        #expect(estimate.uncertainty >= FindSession.bestCase && estimate.uncertainty <= 6)
        #expect(session.samples.count < path.count) // averaged per square
    }

    @Test func ignoresBluetoothsNoReadingValue() {
        var session = FindSession(target: FindTarget(name: "Lamp"), emitterID: "a")
        #expect(session.record(EmitterObservation(emitterID: "a", rssi: 127, position: [0, 1, 0])) == nil)
        #expect(session.filter.value == nil)
        #expect(session.samples.isEmpty)
    }

    @Test func needsEnoughGroundCovered() {
        var session = FindSession(target: FindTarget(name: "tag"), emitterID: "ble|x")
        for i in 0..<3 {
            session.record(EmitterObservation(emitterID: "ble|x", rssi: -60 - i * 5, position: WorldPoint(Double(i), 1, 0)))
        }
        #expect(session.estimate() == nil)
        session.reset(following: "ble|y")
        #expect(session.samples.isEmpty && session.filter.value == nil && session.emitterID == "ble|y")
    }
}
