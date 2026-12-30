import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct StatsTests {
    @Test func percentileInterpolates() throws {
        let xs: [Double] = [10, 20, 30, 40, 50]
        #expect(Stats.percentile(xs, 0) == 10)
        #expect(Stats.percentile(xs, 1) == 50)
        #expect(Stats.median(xs) == 30)
        #expect(try #require(Stats.percentile(xs, 0.9)).isClose(to: 46, within: 1e-9))
        #expect(Stats.median([4, 1, 3, 2]) == 2.5)
        #expect(Stats.median([]) == nil)
    }

    @Test func jitterIsMeanConsecutiveDifference() {
        #expect(Stats.jitter([10, 12, 9, 15]) == (2 + 3 + 6) / 3.0)
        #expect(Stats.jitter([10]) == nil)
    }

    @Test func standardDeviation() throws {
        let sd = try #require(Stats.standardDeviation([2, 4, 4, 4, 5, 5, 7, 9]))
        #expect(sd.isClose(to: 2.138, within: 0.001))
    }
}

@Suite struct ThroughputTests {
    @Test func mbpsFromBytesAndSeconds() {
        #expect(TransferSample(bytes: 12_500_000, duration: 1).mbps == 100)
        #expect(TransferSample(bytes: 10, duration: 0).mbps == 0)
    }

    @Test func aggregateDropsTooShortTransfersAndTakesP90() throws {
        let samples = [TransferSample(bytes: 1000, duration: 0.0001)] // absurd 80 Mbps from a tiny transfer
            + (1...10).map { TransferSample(bytes: $0 * 1_250_000, duration: 1) } // 10…100 Mbps
        let agg = try #require(Throughput.aggregate(samples))
        #expect(agg.isClose(to: 91, within: 1e-9))
    }

    @Test func aggregateFallsBackWhenEverythingIsShort() {
        let samples = [TransferSample(bytes: 1000, duration: 0.001), TransferSample(bytes: 2000, duration: 0.001)]
        #expect(Throughput.aggregate(samples) != nil)
        #expect(Throughput.aggregate([]) == nil)
    }

    @Test func plansGrowAndWalkHasNoTransfers() {
        let quick = SpeedTestPlan.plan(for: .quick), full = SpeedTestPlan.plan(for: .full)
        #expect(quick.download.map(\.bytes) == quick.download.map(\.bytes).sorted())
        #expect(full.download.reduce(0) { $0 + $1.bytes * $1.count } > quick.download.reduce(0) { $0 + $1.bytes * $1.count })
        #expect(SpeedTestPlan.plan(for: .walk).download.isEmpty)
    }
}

@Suite struct CloudflareTests {
    @Test func serverTiming() {
        #expect(CloudflareSpeedServer.serverTimingMs("cfRequestDuration;dur=12.5") == 12.5)
        #expect(CloudflareSpeedServer.serverTimingMs("cdn-cache;desc=MISS, cfRequestDuration;dur=3") == 3)
        #expect(CloudflareSpeedServer.serverTimingMs("other;dur=5") == nil)
        #expect(CloudflareSpeedServer.serverTimingMs(nil) == nil)
    }

    @Test func metaDecodesKnownFieldsAndIgnoresTheRest() throws {
        let json = #"{"clientIp":"203.0.113.5","asOrganization":"Example ISP","colo":"SJC","city":"San Jose","country":"US","extra":1}"#
        let meta = try #require(CloudflareMeta.decode(Data(json.utf8)))
        #expect(meta.asOrganization == "Example ISP")
        #expect(meta.colo == "SJC")
    }

    @Test func urls() {
        #expect(CloudflareSpeedServer.downloadURL(bytes: 1000).absoluteString == "https://speed.cloudflare.com/__down?bytes=1000")
    }
}
