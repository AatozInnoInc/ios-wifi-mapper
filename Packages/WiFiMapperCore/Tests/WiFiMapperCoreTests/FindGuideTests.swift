import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct FindGuideTests {
    @Test func clicksSpeedUpAsYouGetCloser() {
        let intervals = stride(from: 0.0, through: 1, by: 0.1).map(FindGuide.clickInterval)
        #expect(abs(intervals.first! - 1.2) < 1e-9)
        #expect(abs(intervals.last! - 0.08) < 1e-9)
        #expect(zip(intervals, intervals.dropFirst()).allSatisfy { $0 > $1 })
        #expect(FindGuide.clickInterval(closeness: 7) == FindGuide.clickInterval(closeness: 1))
    }

    @Test func advice() {
        func say(_ c: Double?, _ t: RSSIFilter.Trend = .steady, silence: TimeInterval = 0) -> FindGuide.Advice {
            FindGuide.advice(closeness: c, trend: t, silence: silence, patience: 10)
        }
        #expect(say(nil, silence: 60) == .listening) // Never heard, so it can't be lost.
        #expect(say(0.9, silence: 11) == .lost)
        #expect(say(0.9, .colder) == .veryClose)
        #expect(say(0.5, .warmer) == .warmer)
        #expect(say(0.5, .colder) == .colder)
        #expect(say(0.5) == .steady)
    }

    /// Wi-Fi scans arrive about five seconds apart, too far apart for the Bluetooth settings to see any trend.
    @Test func noticesTrendsAtWiFiPace() {
        var wifi = FindGuide.filter(for: .wifiAccessPoint), bluetooth = FindGuide.filter(for: .bluetoothLE)
        for i in 0..<5 {
            let time = Date(timeIntervalSince1970: Double(i) * 5)
            wifi.add(-80 + Double(i) * 5, at: time)
            bluetooth.add(-80 + Double(i) * 5, at: time)
        }
        #expect(wifi.trend == .warmer)
        #expect(bluetooth.trend == .steady)
    }

    /// An iPhone hears the access point it's on once a second, give or take a couple of dB even when it's still.
    @Test func noticesTrendsAtOneReadingASecond() {
        func trend(risingBy step: Double) -> RSSIFilter.Trend {
            var f = FindGuide.filter(for: .wifiAccessPoint, interval: 1)
            for i in 0..<8 { f.add(-70 + Double(i) * step + (i.isMultiple(of: 2) ? 1.5 : -1.5), at: Date(timeIntervalSince1970: Double(i))) }
            return f.trend
        }
        #expect(trend(risingBy: 1) == .warmer)
        #expect(trend(risingBy: -1) == .colder)
        #expect(trend(risingBy: 0) == .steady)
        #expect(FindGuide.patience(for: .wifiAccessPoint, interval: 1) < FindGuide.patience(for: .wifiAccessPoint))
    }

    @Test func forgettingPositionsKeepsTheMeter() {
        var session = FindSession(target: FindTarget(name: "Lamp"), emitterID: "a")
        session.record(EmitterObservation(emitterID: "a", rssi: -60, position: [1, 1, 1]))
        session.forgetPositions()
        #expect(session.samples.isEmpty)
        #expect(session.filter.value == -60)
    }
}
