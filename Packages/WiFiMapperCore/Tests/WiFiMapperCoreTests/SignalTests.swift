import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct SignalGradeTests {
    @Test(arguments: [(-40, 4), (-55, 4), (-56, 3), (-67, 3), (-68, 2), (-75, 2), (-76, 1), (-85, 1), (-86, 0), (-100, 0)])
    func barsAtBoundaries(rssi: Int, bars: Int) {
        #expect(SignalGrade.standard.bars(forRSSI: rssi) == bars)
    }

    @Test func customThresholds() {
        let g = SignalGrade(excellent: -50, good: -60, fair: -70, weak: -80)
        #expect(g.level(forRSSI: -61) == .fair)
        #expect(g.level(forRSSI: -60) == .good)
    }

    @Test func readingBarsUseDBmWhenMeasured() {
        #expect(SignalReading(source: .measured, rssi: -70).bars() == 2)
        #expect(SignalReading(source: .estimated, estimatedBars: 3).bars() == 3)
        #expect(SignalReading(source: .estimated).bars() == 0)
    }

    @Test func snrAndNormalizedBSSID() {
        let r = SignalReading(source: .measured, rssi: -60, noise: -92, bssid: "A:1B:2C:3D:4E:5F")
        #expect(r.snr == 32)
        #expect(r.bssid == "0a:1b:2c:3d:4e:5f")
        #expect(SNRQuality(snr: 32) == .good)
    }
}

@Suite struct BandTests {
    @Test(arguments: [(1, WiFiBand.ghz2_4), (6, .ghz2_4), (11, .ghz2_4), (14, .ghz2_4),
                      (36, .ghz5), (64, .ghz5), (100, .ghz5), (149, .ghz5), (165, .ghz5),
                      (37, .ghz6), (101, .ghz6), (233, .ghz6)])
    func bandFromChannel(channel: Int, band: WiFiBand) {
        #expect(WiFiBand(channel: channel) == band)
    }

    @Test func aKnownBandBeatsTheChannel() throws {
        // Channel 37 is only in 6 GHz, but 149 and 1 are shared.
        let r = SignalReading(source: .measured, rssi: -60, channel: 149, knownBand: .ghz6)
        #expect(r.band == .ghz6)
        #expect(SignalReading(source: .measured, rssi: -60, channel: 149).band == .ghz5)
        // Readings saved before the field existed still open.
        let old = Data(#"{"source":"measured","rssi":-60,"channel":1,"timestamp":0}"#.utf8)
        #expect(try JSONDecoder().decode(SignalReading.self, from: old).band == .ghz2_4)
    }

    @Test func unknownChannel() {
        #expect(WiFiBand(channel: 0) == nil)
        #expect(WiFiBand(channel: 300) == nil)
        #expect(WiFiBand(channel: 38) == nil)
    }
}

@Suite struct EstimatorTests {
    @Test func noInputsMeansNoEstimate() {
        #expect(SignalEstimator.bars(gatewayLatencyMs: nil, gatewayJitterMs: nil, gatewayLoss: nil, downloadMbps: nil) == nil)
    }

    @Test func fastRouterIsFullBars() {
        #expect(SignalEstimator.bars(gatewayLatencyMs: 3, gatewayJitterMs: 1, gatewayLoss: 0, downloadMbps: 300) == 4)
    }

    @Test func slowJitteryLossyIsLow() {
        #expect(SignalEstimator.bars(gatewayLatencyMs: 30, gatewayJitterMs: 40, gatewayLoss: 0, downloadMbps: 50) == 1)
        #expect(SignalEstimator.bars(gatewayLatencyMs: 3, gatewayJitterMs: 1, gatewayLoss: 0.1, downloadMbps: 300) == 1)
        #expect(SignalEstimator.bars(gatewayLatencyMs: 3, gatewayJitterMs: 1, gatewayLoss: 0.5, downloadMbps: 300) == 0)
    }

    @Test func throughputCapsBars() {
        #expect(SignalEstimator.bars(gatewayLatencyMs: 3, gatewayJitterMs: 1, gatewayLoss: 0, downloadMbps: 3) == 1)
        #expect(SignalEstimator.bars(gatewayLatencyMs: nil, gatewayJitterMs: nil, gatewayLoss: nil, downloadMbps: 10) == 2)
    }
}

@Suite struct ShortcutPayloadTests {
    @Test func parsesJSON() throws {
        let text = #"{"RSSI": -61, "Noise": -92, "Channel": 36, "TX Rate": 866.7, "RX Rate": "780 Mbps", "Wi-Fi Standard": "802.11ax", "BSSID": "a0:b1:c2:d3:e4:f5", "Network Name": "Home"}"#
        let r = try #require(ShortcutPayload.parse(text))
        #expect(r.source == .measured)
        #expect(r.rssi == -61)
        #expect(r.noise == -92)
        #expect(r.channel == 36)
        #expect(r.txRateMbps == 866.7)
        #expect(r.rxRateMbps == 780)
        #expect(r.standard == "802.11ax")
        #expect(r.bssid == "a0:b1:c2:d3:e4:f5")
        #expect(r.ssid == "Home")
        #expect(r.band == .ghz5)
    }

    @Test func parsesQueryString() throws {
        let r = try #require(ShortcutPayload.parse("rssi=-70&noise=-95&channel=6&bssid=a0%3Ab1%3Ac2%3Ad3%3Ae4%3Af5"))
        #expect(r.rssi == -70)
        #expect(r.channel == 6)
        #expect(r.bssid == "a0:b1:c2:d3:e4:f5")
    }

    @Test func parsesLinesWithUnitsAndColonsInValues() throws {
        let text = """
        RSSI: -58 dBm
        Noise: −90 dBm
        BSSID: a0:b1:c2:d3:e4:f5
        Channel Number: 149
        TX Rate: 1201 Mbps
        """
        let r = try #require(ShortcutPayload.parse(text))
        #expect(r.rssi == -58)
        #expect(r.noise == -90)
        #expect(r.bssid == "a0:b1:c2:d3:e4:f5")
        #expect(r.channel == 149)
        #expect(r.txRateMbps == 1201)
    }

    /// Word for word what scripts/make-shortcut.py sends, with a detail the phone couldn't read left empty.
    @Test func parsesWhatTheShortcutSends() throws {
        let r = try #require(ShortcutPayload.parse("RSSI: -61\nNoise: \nChannel Number: 36\nTX Rate: 866\nRX Rate: 780\nWi-Fi Standard: 802.11ax\nBSSID: a0:b1:c2:d3:e4:f5\nName: Maple: House"))
        #expect(r.rssi == -61)
        #expect(r.noise == nil)
        #expect(r.channel == 36)
        #expect(r.txRateMbps == 866)
        #expect(r.rxRateMbps == 780)
        #expect(r.standard == "802.11ax")
        #expect(r.bssid == "a0:b1:c2:d3:e4:f5")
        #expect(r.ssid == "Maple: House")
    }

    @Test(arguments: ["", "hello", "rssi=abc", "rssi=0", "rssi=-200", "{\"noise\": -90}"])
    func rejectsUnusablePayloads(text: String) {
        #expect(ShortcutPayload.parse(text) == nil)
    }
}
