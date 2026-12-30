import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct InsightTests {
    func ids(_ r: InsightResult) -> Set<String> { Set(r.recommendations.map(\.id)) }

    @Test func fewSamplesAsksForMore() {
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(), samples: [Fixtures.sample([1, 1], rssi: -50)]))
        #expect(ids(r).contains("more-samples"))
        #expect(!ids(r).contains("healthy"))
    }

    @Test func estimatedOnlyPromptsForShortcut() {
        var s = Fixtures.sample([1, 1], download: 100)
        s.signal = SignalReading(source: .estimated, estimatedBars: 3)
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(), samples: [s]))
        #expect(ids(r).contains("no-dbm"))
    }

    @Test func deadZoneNamesTheRoom() throws {
        let plan = Fixtures.twoRoomPlan()
        let samples = [Fixtures.sample([1, 1], rssi: -50), Fixtures.sample([2, 3], rssi: -55), Fixtures.sample([3, 2], rssi: -52),
                       Fixtures.sample([6, 1], rssi: -80), Fixtures.sample([7, 3], rssi: -83)]
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples))
        let dz = try #require(r.recommendations.first { $0.id == "dead-zones" })
        #expect(dz.severity == .critical)
        #expect(dz.roomIDs.count == 1)
        #expect(dz.detail.contains("Bedroom 2"))
        #expect(r.recommendations.first?.severity == .critical, "most severe first")
    }

    @Test func routerInTheCornerShouldMove() throws {
        let plan = Fixtures.rectanglePlan(width: 16, depth: 8)
        let truth = PathLossModel(p0: -40, exponent: 3.4, wallLossDB: 4)
        let routerPos = PlanPoint(0.5, 0.5)
        let samples = Fixtures.syntheticSamples(ap: routerPos, model: truth, plan: plan, step: 2)
        let router = AccessPoint(name: "Router", position: [routerPos.x, 0.2, routerPos.y])
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples, accessPoints: [router], floorY: 0))
        #expect(r.modelIsFitted)
        #expect(r.model.exponent.isClose(to: 3.4, within: 0.2))
        let move = try #require(r.recommendations.first { $0.id == "move-router" })
        #expect(try #require(move.suggestedPosition).distance(to: [8, 4]) < 2)
        #expect(ids(r).contains("router-low"))
        #expect(ids(r).contains("router-exterior-wall"))
    }

    @Test func largeFloorSuggestsMeshNode() throws {
        let plan = Fixtures.rectanglePlan(width: 30, depth: 12)
        let truth = PathLossModel(p0: -40, exponent: 3.5, wallLossDB: 4)
        let routerPos = PlanPoint(15, 6)
        let samples = Fixtures.syntheticSamples(ap: routerPos, model: truth, plan: plan, step: 3)
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples,
                                                      accessPoints: [AccessPoint(name: "R", position: [15, 1.5, 6])], floorY: 0))
        let node = try #require(r.recommendations.first { $0.id == "add-node" })
        #expect(node.suggestedPosition != nil)
        #expect(!ids(r).contains("move-router"))
    }

    @Test func tvNextToRouter() {
        let plan = Fixtures.twoRoomPlan() // TV at (0.3, 2)
        let samples = (0..<6).map { Fixtures.sample([Double($0) + 1, 2], rssi: -45 - $0 * 4) }
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples,
                                                      accessPoints: [AccessPoint(name: "R", position: [0.4, 1.0, 2.3])], floorY: 0))
        #expect(ids(r).contains("router-enclosed"))
    }

    @Test func ispBottleneckAgainstPlan() throws {
        let plan = Fixtures.rectanglePlan()
        let samples = [Fixtures.sample([1, 1], rssi: -48, download: 90, gateway: 3),
                       Fixtures.sample([2, 1], rssi: -50, download: 95, gateway: 3),
                       Fixtures.sample([5, 3], rssi: -62, download: 92, gateway: 4)]
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples, subscribedDownloadMbps: 500))
        let rec = try #require(r.recommendations.first { $0.id == "isp-bottleneck" })
        #expect(rec.title.contains("internet connection"))
    }

    @Test func ispCapWithoutPlan() {
        let samples = [Fixtures.sample([1, 1], rssi: -48, download: 90), Fixtures.sample([2, 1], rssi: -50, download: 95),
                       Fixtures.sample([5, 3], rssi: -65, download: 91), Fixtures.sample([7, 3], rssi: -70, download: 89),
                       Fixtures.sample([9, 5], rssi: -72, download: 92)]
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(), samples: samples))
        #expect(ids(r).contains("isp-cap"))
    }

    @Test func bufferbloatAndLatencyAndNoise() {
        let samples = (0..<5).map { i in
            Fixtures.sample([Double(i * 2) + 0.5, 3], rssi: -55, download: 200, latency: 80, loaded: 300, gateway: 3, noise: -75)
        }
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(), samples: samples))
        let rec = r.recommendations.first { $0.id == "bufferbloat" }
        #expect(rec?.severity == .warning)
        #expect(ids(r).contains("isp-latency"))
        #expect(ids(r).contains("high-noise"))
    }

    @Test func congestionAndBandAdvice() {
        let samples = (0..<5).map { i in
            Fixtures.sample([Double(i * 2) + 0.5, 3], rssi: -55, channel: 6, download: 200, gateway: 8, gatewayJitter: 25)
        }
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(), samples: samples))
        #expect(ids(r).contains("congestion"))
        #expect(ids(r).contains("use-5ghz"))
    }

    @Test func stickyClient() {
        let plan = Fixtures.rectanglePlan(width: 20, depth: 6)
        let a = AccessPoint(name: "A", position: [1, 1, 3], bssids: ["aa:aa:aa:aa:aa:01"])
        let b = AccessPoint(name: "B", kind: .meshNode, position: [19, 1, 3], bssids: ["bb:bb:bb:bb:bb:01"])
        let samples = [Fixtures.sample([17, 3], rssi: -78, bssid: "aa:aa:aa:aa:aa:01")]
            + (0..<4).map { Fixtures.sample([Double($0) + 1, 2], rssi: -50, bssid: "aa:aa:aa:aa:aa:01") }
        let r = InsightEngine.evaluate(InsightContext(plan: plan, samples: samples, accessPoints: [a, b]))
        #expect(ids(r).contains("sticky-client"))
    }

    @Test func healthyWhenNothingIsWrong() {
        let samples = (0..<6).map { i in
            Fixtures.sample([Double(i) + 2, 3], rssi: -50, channel: 36, download: 400, upload: 50, latency: 15, loaded: 25, gateway: 2, gatewayJitter: 1)
        }
        let r = InsightEngine.evaluate(InsightContext(plan: Fixtures.rectanglePlan(width: 8, depth: 6), samples: samples,
                                                      accessPoints: [AccessPoint(name: "R", position: [4, 1.5, 3])], floorY: 0))
        #expect(r.recommendations.allSatisfy { $0.severity < .warning }, "\(r.recommendations.map(\.id))")
        #expect(ids(r).contains("healthy"))
    }
}

@Suite struct ScoringTests {
    @Test func gradesFromScores() {
        #expect(LetterGrade(score: 95) == .a)
        #expect(LetterGrade(score: 75) == .b)
        #expect(LetterGrade(score: 10) == .f)
        #expect(LetterGrade.a > LetterGrade.c)
    }

    @Test func scoreRewardsBetterWiFi() throws {
        let great = [Fixtures.sample([1, 1], rssi: -50, download: 300, upload: 50, latency: 10, loaded: 15)]
        let poor = [Fixtures.sample([1, 1], rssi: -82, download: 4, upload: 1, latency: 120, loaded: 400)]
        #expect(try #require(WiFiScore.score(great)) > 95)
        #expect(try #require(WiFiScore.score(poor)) < 10)
        #expect(WiFiScore.score([]) == nil)
    }

    @Test func estimatedBarsCountWhenNoDBm() throws {
        var s = Fixtures.sample([1, 1], download: 100)
        s.signal = SignalReading(source: .estimated, estimatedBars: 4)
        #expect(try #require(WiFiScore.score([s])) > 95)
    }

    @Test func floorReportWeightsRoomsByArea() throws {
        let plan = Fixtures.twoRoomPlan()
        let samples = [Fixtures.sample([1, 1], rssi: -50), Fixtures.sample([6, 1], rssi: -85)]
        let report = FloorReport.make(plan: plan, samples: samples)
        #expect(report.rooms.count == 2)
        let left = try #require(report.rooms.first { $0.medianRSSI == -50 })
        #expect(left.grade == .a)
        #expect(try #require(report.score).isClose(to: 50, within: 1e-9))
        #expect(report.sampleCount == 2)
    }
}
