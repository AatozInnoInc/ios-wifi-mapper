import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct PathLossTests {
    @Test func predictionFollowsLogDistance() {
        let m = PathLossModel(p0: -40, exponent: 3, wallLossDB: 5)
        #expect(m.predict(distance: 1, wallUnits: 0) == -40)
        #expect(m.predict(distance: 10, wallUnits: 0) == -70)
        #expect(m.predict(distance: 10, wallUnits: 2) == -80)
        // Closer than 0.5 m is clamped.
        #expect(m.predict(distance: 0.01, wallUnits: 0) == m.predict(distance: 0.5, wallUnits: 0))
    }

    @Test func leastSquaresSolvesExactSystem() throws {
        let b = try #require(PathLossFitter.solveLeastSquares([[1, 1], [1, 2], [1, 3]], [3, 5, 7]))
        #expect(b[0].isClose(to: 1, within: 1e-9) && b[1].isClose(to: 2, within: 1e-9))
        #expect(PathLossFitter.solveLeastSquares([[1, 1], [2, 2]], [1, 2]) == nil) // singular
    }

    @Test func fitRecoversModelWithWalls() throws {
        let plan = Fixtures.twoRoomPlan()
        let truth = PathLossModel(p0: -42, exponent: 2.8, wallLossDB: 6)
        let ap = PlanPoint(1.5, 1.0)
        let pts = PlacementOptimizer.floorPoints(plan, step: 0.7)
        let samples = pts.map { ($0, truth.predict(at: $0, from: ap, plan: plan)) }
        let fit = try #require(PathLossFitter.fit(ap: ap, samples: samples, plan: plan))
        #expect(fit.model.p0.isClose(to: -42, within: 0.01))
        #expect(fit.model.exponent.isClose(to: 2.8, within: 0.01))
        #expect(fit.model.wallLossDB.isClose(to: 6, within: 0.01))
        #expect(fit.rmsError < 0.01)
    }

    @Test func fitWithoutWallsKeepsTypicalWallLoss() throws {
        let plan = Fixtures.rectanglePlan()
        let ap = PlanPoint(1, 1)
        let samples = PlacementOptimizer.floorPoints(plan, step: 1).map { ($0, -40 - 30 * log10(max($0.distance(to: ap), 0.5))) }
        let fit = try #require(PathLossFitter.fit(ap: ap, samples: samples, plan: plan))
        #expect(fit.model.exponent.isClose(to: 3, within: 0.01))
        #expect(fit.model.wallLossDB == PathLossModel.typical.wallLossDB)
    }

    @Test func implausibleExponentIsClamped() throws {
        // Signal *rising* with distance: the unconstrained fit would give a negative exponent.
        let samples = (1...6).map { (PlanPoint(Double($0), 0), -80 + Double($0) * 3) }
        let fit = try #require(PathLossFitter.fit(ap: .zero, samples: samples, plan: FloorPlan()))
        #expect(PathLossModel.exponentRange.contains(fit.model.exponent))
    }

    @Test func needsSpreadInDistance() {
        let samples = (0..<5).map { i in (PlanPoint(cos(Double(i)) * 3, sin(Double(i)) * 3), -60.0) }
        #expect(PathLossFitter.fit(ap: .zero, samples: samples, plan: FloorPlan()) == nil)
    }
}

@Suite struct LocatorTests {
    @Test func findsTheRouterFromNoiseFreeSamples() throws {
        let plan = Fixtures.twoRoomPlan()
        let truth = PathLossModel(p0: -40, exponent: 3, wallLossDB: 5)
        let ap = PlanPoint(6.2, 2.9)
        let samples = PlacementOptimizer.floorPoints(plan, step: 0.9).map { ($0, truth.predict(at: $0, from: ap, plan: plan)) }
        let found = try #require(APLocator.locate(samples: samples, plan: plan))
        #expect(found.position.distance(to: ap) < 0.3)
        #expect(found.fit.model.exponent.isClose(to: 3, within: 0.3))
    }

    @Test func flatSignalCantBeLocated() {
        let samples = (0..<6).map { (PlanPoint(Double($0), 1), -60.0 + Double($0 % 2)) }
        #expect(APLocator.locate(samples: samples, plan: Fixtures.rectanglePlan()) == nil)
    }

    @Test func mergesRadiosOfOneDevice() {
        let plan = Fixtures.rectanglePlan()
        let truth = PathLossModel(p0: -40, exponent: 3, wallLossDB: 4)
        let ap = PlanPoint(2, 2)
        let a = Fixtures.syntheticSamples(ap: ap, model: truth, plan: plan, bssid: "aa:bb:cc:dd:ee:01")
        let b = Fixtures.syntheticSamples(ap: ap, model: truth, plan: plan, bssid: "aa:bb:cc:dd:ee:02")
        let found = APLocator.locateAll(a + b, plan: plan)
        #expect(found.count == 1)
        #expect(Set(found.first?.bssids ?? []) == ["aa:bb:cc:dd:ee:01", "aa:bb:cc:dd:ee:02"])
    }
}

@Suite struct PlacementTests {
    let plan = Fixtures.rectanglePlan(width: 16, depth: 8)
    let model = PathLossModel(p0: -40, exponent: 3.2, wallLossDB: 4)

    @Test func bestSingleIsNearTheMiddle() throws {
        let best = try #require(PlacementOptimizer.bestSingle(model: model, plan: plan))
        #expect(best.position.distance(to: [8, 4]) < 1.5)
        let corner = try #require(PlacementOptimizer.coverage(aps: [[0.5, 0.5]], model: model, plan: plan))
        #expect(best.coverage > corner.coverage)
    }

    @Test func secondNodeAddsCoverageAndKeepsBackhaul() throws {
        let router = PlanPoint(1, 1)
        let before = try #require(PlacementOptimizer.coverage(aps: [router], model: model, plan: plan))
        let node = try #require(PlacementOptimizer.bestAdditional(existing: [router], model: model, plan: plan))
        #expect(node.coverage > before.coverage)
        #expect(model.predict(at: node.position, from: router, plan: plan) >= -65)
    }

    @Test func predictedHeatmapPeaksAtTheAP() throws {
        let grid = try #require(PlacementOptimizer.predictedHeatmap(aps: [[8, 4]], model: model, plan: plan))
        let center = try #require(grid.value(at: [8, 4]))
        let edge = try #require(grid.value(at: [15.8, 7.8]))
        #expect(center > edge)
        #expect(grid.definedValues.max() == center)
    }
}
