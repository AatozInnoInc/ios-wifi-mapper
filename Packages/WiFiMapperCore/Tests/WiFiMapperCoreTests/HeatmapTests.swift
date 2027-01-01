import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct HeatmapTests {
    @Test func exactAtSamplesAndBetweenElsewhere() throws {
        let plan = Fixtures.rectanglePlan()
        let grid = try #require(Heatmap.interpolate([(PlanPoint(1.125, 1.125), -40), (PlanPoint(8.875, 4.875), -80)],
                                                    plan: plan, options: HeatmapOptions(maxDistance: 20)))
        #expect(grid.value(at: [1.125, 1.125]) == -40)
        #expect(grid.value(at: [8.875, 4.875]) == -80)
        let mid = try #require(grid.value(at: [5, 3]))
        #expect(mid > -80 && mid < -40)
    }

    @Test func cellsOffTheFloorAreBlank() throws {
        // L-shaped floor: the missing corner must stay blank.
        let plan = FloorPlan.traced(outline: [[0, 0], [4, 0], [4, 2], [2, 2], [2, 4], [0, 4]])
        let grid = try #require(Heatmap.interpolate([(PlanPoint(1, 1), -50)], plan: plan,
                                                    options: HeatmapOptions(maxDistance: 20)))
        #expect(grid.value(at: [1, 3]) != nil)
        #expect(grid.value(at: [3, 3]) == nil)
    }

    @Test func farFromSamplesIsBlankNotGuessed() throws {
        let grid = try #require(Heatmap.interpolate([(PlanPoint(1, 1), -50)], plan: Fixtures.rectanglePlan(),
                                                    options: HeatmapOptions(maxDistance: 3)))
        #expect(grid.value(at: [1.5, 1.5]) != nil)
        #expect(grid.value(at: [9, 5]) == nil)
    }

    @Test func wallsStopReadingsLeakingAcross() throws {
        let plan = Fixtures.twoRoomPlan()
        // Strong reading in the left room, weak in the right; probe just right of the shared wall, away from the door.
        let samples = [(point: PlanPoint(3.5, 0.6), value: -40.0), (point: PlanPoint(6.5, 0.6), value: -80.0)]
        let open = try #require(Heatmap.interpolate(samples, plan: FloorPlan(rooms: plan.rooms), options: HeatmapOptions(maxDistance: 20)))
        let walled = try #require(Heatmap.interpolate(samples, plan: plan, options: HeatmapOptions(maxDistance: 20)))
        let probe = PlanPoint(4.6, 0.6)
        let a = try #require(open.value(at: probe)), b = try #require(walled.value(at: probe))
        #expect(b < a - 5, "the wall should pull the right room's cells toward the right room's reading")
    }

    @Test func noPlanFallsBackToSampleBounds() throws {
        let grid = try #require(Heatmap.interpolate([(PlanPoint(0, 0), -50), (PlanPoint(3, 0), -60)], plan: FloorPlan()))
        #expect(grid.bounds.min.x <= -1 && grid.bounds.max.x >= 4)
        #expect(Heatmap.interpolate([], plan: FloorPlan()) == nil)
    }

    @Test func coverageFractionAndDifference() throws {
        let g1 = HeatmapGrid<Double>(origin: .zero, cellSize: 1, columns: 2, rows: 2, values: [-50, -70, nil, -60])
        #expect(try #require(g1.fraction(meeting: -67)).isClose(to: 2.0 / 3.0, within: 1e-12))
        #expect(g1.fraction(meeting: -65, higherIsBetter: false) == 1.0 / 3.0)
        let g2 = HeatmapGrid<Double>(origin: .zero, cellSize: 1, columns: 2, rows: 2, values: [-45, -75, -60, nil])
        let d = try #require(HeatmapGrid.difference(after: g2, before: g1))
        #expect(d.values == [5, -5, nil, nil])
        let other = HeatmapGrid<Double>(origin: .zero, cellSize: 0.5, columns: 2, rows: 2, values: [1, 1, 1, 1])
        #expect(HeatmapGrid.difference(after: other, before: g1) == nil)
    }

    @Test func nearestLabelRespectsWalls() throws {
        let plan = Fixtures.twoRoomPlan()
        let grid = try #require(Heatmap.nearestLabel([(PlanPoint(3, 0.5), "left"), (PlanPoint(7, 2), "right")], plan: plan))
        // Geometrically closer to "left", but behind the shared wall.
        #expect(grid.value(at: [4.6, 0.6]) == "right")
        #expect(grid.value(at: [1, 1]) == "left")
    }

    @Test func suggestsTheLeastTestedSpot() throws {
        let plan = Fixtures.rectanglePlan()
        let p = try #require(Heatmap.nextSuggestedPoint(plan: plan, sampled: [[1, 1]]))
        #expect(p.x > 8 && p.y > 4)
        let everywhere = PlacementOptimizer.floorPoints(plan, step: 2)
        #expect(Heatmap.nextSuggestedPoint(plan: plan, sampled: everywhere) == nil)
    }
}

@Suite struct ColorTests {
    @Test func rampEndsAndMiddle() {
        #expect(ColorRamp.quality.color(at: 0) == RGBA(215, 48, 39))
        #expect(ColorRamp.quality.color(at: 1) == RGBA(26, 152, 80))
        #expect(ColorRamp.quality.color(at: -5) == RGBA(215, 48, 39))
        #expect(ColorRamp.quality.color(at: .nan) == RGBA(215, 48, 39))
        #expect(ColorRamp.quality.color(at: 0.5) == RGBA(253, 205, 80))
        #expect(RGBA(255, 0, 16).hex == "#FF0010")
    }

    @Test func metricNormalization() {
        #expect(Metric.rssi.normalized(-45) == 1)
        #expect(Metric.rssi.normalized(-90) == 0)
        #expect(Metric.latency.normalized(10) == 1) // lower is better
        #expect(Metric.latency.normalized(120) == 0)
        // Log scale: 50 Mbps is the midpoint of 5…500.
        #expect(Metric.download.normalized(50).isClose(to: 0.5, within: 1e-9))
    }

    @Test func rasterIsTransparentWhereBlank() {
        let g = HeatmapGrid<Double>(origin: .zero, cellSize: 1, columns: 2, rows: 1, values: [-45, nil])
        let px = HeatmapRaster.rgba(g) { Metric.rssi.normalized($0) }
        #expect(px.count == 8)
        #expect(Array(px[0..<4]) == [26, 152, 80, 200])
        #expect(Array(px[4..<8]) == [0, 0, 0, 0])
    }

    @Test func paletteIsStable() {
        let a = HeatmapRaster.palette(for: ["b", "a", "b"])
        let b = HeatmapRaster.palette(for: ["a", "b"])
        #expect(a == b)
        #expect(a["a"] != a["b"])
    }
}

@Suite struct MetricReadingTests {
    private let estimated = SurveySample(position: [0, 1, 0], signal: SignalReading(source: .estimated, estimatedBars: 3),
                                         speed: SpeedTestResult(profile: .quick, downloadMbps: 412, timestamp: Date()))

    @Test func measuredValuesComeWithTheirPlaceOnTheScale() {
        let s = SurveySample(position: [0, 1, 0], signal: SignalReading(source: .measured, rssi: -45))
        #expect(Metric.rssi.reading(of: s) == .value("-45 dBm", level: 1))
        #expect(Metric.download.reading(of: estimated) == .value("412 Mbps", level: Metric.download.normalized(412)))
    }

    @Test func anEstimateIsNeverANumberOfDBm() {
        #expect(Metric.rssi.reading(of: estimated) == .estimate(bars: 3))
        #expect(Metric.rssi.reading(of: estimated).level == 0.75)
        // Nor does it stand in for anything else.
        for metric in [Metric.snr, .noise, .txRate, .upload] { #expect(metric.reading(of: estimated) == .missing) }
    }
}
