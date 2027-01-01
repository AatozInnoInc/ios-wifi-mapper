#if os(iOS)
import RealityKit
import SwiftUI
import XCTest
@testable import WiFiMapper
import WiFiMapperCore

@MainActor
final class ARTests: XCTestCase {
    // MARK: Colors

    func testEveryThemeBringsItsOwnColors() {
        for theme in DarkTheme.all {
            let c = ARColors(theme.palette), p = theme.palette
            XCTAssertTrue(same(c.accent, p.accent ?? Color(.accent)), theme.name)
            XCTAssertTrue(same(c.findAccent, p.find.warm), theme.name)
            XCTAssertTrue(same(c.wall, p.plan.wall) && same(c.window, p.plan.window), theme.name)
            XCTAssertTrue(same(c.heat(at: 0), p.find.cool) && same(c.heat(at: 1), p.find.hot), theme.name)
        }
        XCTAssertNotEqual(ARColors(DarkTheme.spaceCow.palette), ARColors(DarkTheme.withID("jade").palette))
    }

    /// WCAG: 4.5 for text, and 3 for lines against the dark that's put behind them.
    func testLabelsCanBeReadInEveryTheme() {
        for theme in DarkTheme.all {
            let c = ARColors(theme.palette)
            XCTAssertGreaterThanOrEqual(contrast(c.text, c.card), 4.5, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(c.accent, c.card), 3, theme.name)
        }
    }

    func testSignalColorsDoNotFollowTheTheme() {
        XCTAssertEqual(ARSceneRenderer.color(of: .value("", level: 1)), ARSceneRenderer.uiColor(ColorRamp.quality.color(at: 1)))
        XCTAssertEqual(ARSceneRenderer.color(of: .estimate(bars: 2)), ARSceneRenderer.uiColor(ColorRamp.quality.color(at: 0.5)))
        XCTAssertNil(ARSceneRenderer.color(of: .missing))
    }

    // MARK: Shapes

    /// A shape that's cut off at the edge of its picture shows as a square in the air.
    func testShapesFadeOutBeforeTheirEdge() throws {
        for shape in Glow.Shape.allCases where shape != .fade {
            let image = try XCTUnwrap(Glow.maskImage(shape))
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            let n = image.width
            func value(_ x: Int, _ y: Int) -> UInt8 { data[(y * n + x) * 4] }
            XCTAssertGreaterThan((0..<n * n).map { data[$0 * 4] }.max()!, 200, "\(shape)")
            XCTAssertLessThan((0..<n).flatMap { [value($0, 0), value($0, n - 1)] }.max()!, 12, "\(shape), top and bottom")
            // A line runs off both ends on purpose.
            if shape != .line { XCTAssertLessThan((0..<n).flatMap { [value(0, $0), value(n - 1, $0)] }.max()!, 12, "\(shape), sides") }
            // Opaque, because RealityKit divides by transparency.
            XCTAssertEqual(data[3], 255, "\(shape)")
        }
    }

    // MARK: Pins

    func testANewTestAddsOnePinAndLeavesTheOthers() throws {
        let r = renderer()
        let samples = (0..<4).map { sample(at: Double($0), rssi: -50) }
        r.showSamples(Array(samples.prefix(3)), metric: .rssi, floorY: 0, landing: false)
        let before = r.pins
        XCTAssertEqual(before.count, 3)
        r.showSamples(samples, metric: .rssi, floorY: 0, landing: true)
        XCTAssertEqual(r.pins.count, 4)
        for (id, pin) in before { XCTAssertTrue(r.pins[id] === pin) }
    }

    func testAnotherMetricRelabelsThePinsInPlace() throws {
        let r = renderer()
        let s = sample(at: 0, rssi: -50, download: 412)
        r.showSamples([s], metric: .rssi, floorY: 0, landing: false)
        let pin = try XCTUnwrap(r.pins[s.id])
        XCTAssertEqual(pin.reading, Metric.rssi.reading(of: s))
        r.showSamples([s], metric: .download, floorY: 0, landing: false)
        XCTAssertTrue(r.pins[s.id] === pin)
        XCTAssertEqual(pin.reading, Metric.download.reading(of: s))
    }

    func testDeletedTestsLoseTheirPinsAndWalkingLeavesDots() {
        let r = renderer()
        let test = sample(at: 0, rssi: -50), step = SurveySample(kind: .walk, position: [1, 1, 1])
        r.showSamples([test, step], metric: .rssi, floorY: 0, landing: false)
        XCTAssertEqual([r.pins.count, r.dots.count], [1, 1])
        r.showSamples([], metric: .rssi, floorY: 0, landing: false)
        XCTAssertEqual([r.pins.count, r.dots.count], [0, 0])
    }

    /// A pin starts where the phone is, so it must not show until the phone has moved away.
    func testAPinFallsAndComesToRest() {
        XCTAssertEqual(TestPin.drop(0), 0.7, accuracy: 0.001)
        XCTAssertEqual(TestPin.drop(0.3), 0, accuracy: 0.001)
        XCTAssertGreaterThan(TestPin.drop(0.45), 0.03)
        XCTAssertEqual(TestPin.drop(0.7), 0)
    }

    func testAClosedScreenLeavesNothingBehind() {
        weak var stage: ARStage?
        weak var renderer: ARSceneRenderer?
        autoreleasepool {
            let s = ARStage(view: ARView(frame: CGRect(x: 0, y: 0, width: 200, height: 400), cameraMode: .nonAR, automaticallyConfigureSession: false), isStill: false)
            let r = ARSceneRenderer(stage: s, colors: ARColors(.spaceCow))
            r.showSamples([sample(at: 0, rssi: -50)], metric: .rssi, floorY: 0, landing: true)
            r.showAccessPoints([AccessPoint(name: "Router", kind: .router, position: [0, 1, 0])], ghost: [1, 1], floorY: 0)
            r.showMeasuring(at: [0, 1, 0], floorY: 0)
            (stage, renderer) = (s, r)
            s.stop()
        }
        XCTAssertNil(stage)
        XCTAssertNil(renderer)
    }

    // MARK: Finding

    /// As far as a simulator goes: the view for a real camera, which never gets a picture here.
    func testTheCameraScreenTakesResultsBeforeTrackingStarts() throws {
        let scene = FindScene()
        scene.show(closeness: 0.4) // Nothing to draw on yet.
        scene.show(nil as FindEstimate?)
        let view = scene.start(ARColors(.spaceCow))
        XCTAssertNil(scene.position)
        scene.show(Trail.spots([([1, 2], -60), ([3, 2], -50)], cellSize: 0.5))
        scene.show(closeness: 0.7)
        let emitter = SampleData.sightings[0].emitter
        var hunt = FindSession(target: FindTarget(address: emitter.address, name: emitter.name), emitterID: emitter.id)
        for o in SampleData.walk(to: emitter) { hunt.record(o) }
        scene.show(try XCTUnwrap(hunt.estimate()))
        scene.show(try XCTUnwrap(hunt.estimate(plan: SampleData.plan)))
        XCTAssertEqual(view.scene.anchors.count, 1)
        scene.show(nil as FindEstimate?)
        XCTAssertNil(scene.direction)
        scene.stop()
    }

    func testATableIsNotTheFloor() {
        typealias S = FloorLevel.Surface
        // Seen first, with the phone held level at 1.4 m: nothing to stand things on yet.
        let table = S(y: 0.75, area: 1.2, kind: .furniture), bed = S(y: 0.5, area: 3, kind: .unknown)
        XCTAssertNil(FloorLevel.choose([table, bed], eye: 1.4))
        // Not called a floor yet, but too low to be anything else.
        XCTAssertEqual(FloorLevel.choose([table, bed, S(y: 0.02, area: 0.3, kind: .unknown)], eye: 1.4), 0.02)
        // A reflection in a shiny floor can look like another one below it.
        XCTAssertEqual(FloorLevel.choose([S(y: 0, area: 6, kind: .floor), S(y: -0.9, area: 0.2, kind: .floor), bed], eye: 1.4), 0)
    }

    func testRipplesStopAtAWall() {
        let eye = SIMD3<Float>(0, 1.4, 0)
        let open = FindScene.reach(from: eye, hit: nil, floor: 0)
        XCTAssertEqual(FindScene.reach(from: eye, hit: [3, 0.05, 0, 1], floor: 0), open, "That's the floor")
        XCTAssertEqual(FindScene.reach(from: eye, hit: [0, 0.6, -2, 1], floor: 0), 2, accuracy: 0.001)
    }

    func testTheGlowSuitsTheRoomAndTheDistance() {
        XCTAssertEqual(ARStage.light(in: 1000), 1)
        XCTAssertLessThan(ARStage.light(in: 200), 0.6)
        XCTAssertGreaterThan(ARStage.light(in: 0), 0.4, "Still visible in the dark")
        XCTAssertEqual(FindScene.beaconWidth(at: 4), 1)
        XCTAssertLessThan(FindScene.beaconWidth(at: 0.4), 0.2)
    }

    func testTheArrowKnowsLeftFromRight() throws {
        let eye = SIMD3<Float>(0, 1.5, 0), ahead = SIMD3<Float>(0, -0.2, -1)
        func turn(_ x: Float, _ z: Float) throws -> Double { try XCTUnwrap(FindScene.direction(to: [x, 0, z], from: eye, looking: ahead)).turn }
        XCTAssertEqual(try turn(0, -3), 0, accuracy: 0.001)
        XCTAssertEqual(try turn(3, 0), .pi / 2, accuracy: 0.001)
        XCTAssertEqual(try turn(-3, 0), -.pi / 2, accuracy: 0.001)
        XCTAssertEqual(abs(try turn(0, 3)), .pi, accuracy: 0.001)
        // Along the floor, however high the phone is.
        XCTAssertEqual(try XCTUnwrap(FindScene.direction(to: [3, 0, -4], from: eye, looking: ahead)).distance, 5, accuracy: 0.001)
        XCTAssertNil(FindScene.direction(to: [3, 0, 0], from: eye, looking: [0, -1, 0]))
    }

    func testTheTrailKeepsASpotAsItsAverageMoves() {
        let first = Trail.spots([([1.1, 2.2], -65)], cellSize: 0.5), later = Trail.spots([([1.3, 2.4], -35), ([-0.1, 0], -95)], cellSize: 0.5)
        XCTAssertEqual(first[0].key, later[0].key)
        XCTAssertEqual(first[0].closeness, 0.5)
        XCTAssertEqual(later.map(\.closeness), [1, 0])
        XCTAssertEqual(later[1].key, Trail.Key(x: -1, y: 0))
    }

    // MARK: Helpers

    private func renderer() -> ARSceneRenderer {
        let stage = ARStage(view: ARView(frame: CGRect(x: 0, y: 0, width: 200, height: 400), cameraMode: .nonAR, automaticallyConfigureSession: false))
        return ARSceneRenderer(stage: stage, colors: ARColors(.spaceCow))
    }

    private func sample(at x: Double, rssi: Int, download: Double? = nil) -> SurveySample {
        SurveySample(position: [x, 1.2, 0], signal: SignalReading(source: .measured, rssi: rssi),
                     speed: download.map { SpeedTestResult(profile: .quick, downloadMbps: $0, timestamp: Date()) })
    }

    private func parts(_ c: UIColor) -> [Double] {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }

    private func same(_ a: UIColor, _ b: Color) -> Bool {
        let dark = UIColor(b).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        return zip(parts(a), parts(dark)).allSatisfy { abs($0 - $1) < 0.004 }
    }

    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        func luminance(_ c: UIColor) -> Double {
            let l = parts(c).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
#endif
