import Foundation
import Testing
@testable import WiFiMapperCore

@Suite struct GeometryTests {
    let square = Polygon([[0, 0], [4, 0], [4, 4], [0, 4]])

    @Test func polygonBasics() {
        #expect(square.area == 16)
        #expect(square.signedArea > 0)
        #expect(square.centroid == PlanPoint(2, 2))
        #expect(square.perimeter == 16)
        #expect(square.contains([1, 1]))
        #expect(!square.contains([5, 1]))
    }

    @Test func lShapedCentroidAndContainment() {
        let l = Polygon([[0, 0], [4, 0], [4, 2], [2, 2], [2, 4], [0, 4]])
        #expect(l.area == 12)
        #expect(!l.contains([3, 3]))
        #expect(l.contains([1, 3]))
    }

    @Test func segmentIntersectionAndDistance() {
        let s = Segment([0, 0], [4, 0])
        #expect(s.intersects(Segment([2, -1], [2, 1])))
        #expect(!s.intersects(Segment([5, -1], [5, 1])))
        #expect(!s.intersects(Segment([0, 1], [4, 1]))) // parallel
        #expect(s.distance(to: [2, 3]) == 3)
        #expect(s.distance(to: [6, 0]) == 2)
        #expect(Segment([0, 0], [1, 1]).angle.isClose(to: .pi / 4, within: 1e-12))
        #expect(Segment([1, 1], [0, 0]).angle.isClose(to: .pi / 4, within: 1e-12))
    }

    @Test func convexHullDropsInteriorPoints() {
        let hull = convexHull([[0, 0], [2, 0], [2, 2], [0, 2], [1, 1], [1, 0]])
        #expect(Set(hull.map { [$0.x, $0.y] }) == Set([[0, 0], [2, 0], [2, 2], [0, 2]]))
    }

    @Test func transformYawMapsXAxisOnFloor() {
        let t = Transform4.yaw(.pi / 2, translation: [1, 0, 2])
        let p = t.apply([1, 0, 0])
        #expect(p.x.isClose(to: 1, within: 1e-12))
        #expect(p.z.isClose(to: 1, within: 1e-12))
    }

    @Test func backgroundCalibration() throws {
        let bg = try #require(BackgroundImage.calibrated(filename: "plan.png", pixelSize: [1000, 500],
                                                         pixelA: [100, 100], pixelB: [300, 100], distanceMetres: 4))
        #expect(bg.metresPerPixel == 0.02)
        #expect(bg.planPoint(forPixel: [1000, 500]) == PlanPoint(20, 10))
        #expect(bg.pixel(for: [2, 2]) == PlanPoint(100, 100))
        #expect(BackgroundImage.calibrated(filename: "x", pixelSize: [1, 1], pixelA: [1, 1], pixelB: [1, 1], distanceMetres: 3) == nil)
    }
}

@Suite struct FloorPlanTests {
    @Test func tracedPlanHasExteriorWallsAndOneRoom() {
        let plan = Fixtures.rectanglePlan()
        #expect(plan.walls.count == 4)
        #expect(plan.walls.allSatisfy { $0.isExterior })
        #expect(plan.rooms.count == 1)
        #expect(plan.totalArea == 60)
        #expect(plan.isOnFloor([5, 3]))
        #expect(!plan.isOnFloor([11, 3]))
    }

    @Test func doorsLetSignalThroughWallsDont() {
        let plan = Fixtures.twoRoomPlan()
        // Through the door in the shared wall: no wall charged.
        #expect(plan.wallsCrossed(from: [2, 2], to: [6, 2]).isEmpty)
        // Through the solid part of the shared wall: one drywall.
        #expect(plan.wallsCrossed(from: [2, 0.5], to: [6, 0.5]).count == 1)
        #expect(plan.wallLossUnits(from: [2, 0.5], to: [6, 0.5]) == 1)
    }

    @Test func materialsScaleWallLoss() {
        var plan = Fixtures.twoRoomPlan()
        let i = plan.walls.firstIndex { $0.id == Fixtures.sharedWallID }!
        plan.walls[i].material = .brick
        #expect(plan.wallLossUnits(from: [2, 0.5], to: [6, 0.5]).isClose(to: 8.0 / 3.0, within: 1e-9))
    }

    @Test func dominantAngleOfRotatedRectangle() {
        let t = 0.3
        let rot = { (p: PlanPoint) in PlanPoint(p.x * cos(t) - p.y * sin(t), p.x * sin(t) + p.y * cos(t)) }
        let plan = FloorPlan.traced(outline: [[0, 0], [6, 0], [6, 4], [0, 4]].map(rot))
        #expect(plan.dominantAngle.isClose(to: t, within: 1e-9))
    }
}

@Suite struct FloorGridTests {
    private func plan(_ rooms: [PlanPoint]...) -> FloorPlan {
        FloorPlan(rooms: rooms.map { Room(name: "Room", polygon: Polygon($0)) })
    }

    @Test func linesAreAMetreApart() {
        let lines = plan([[0.5, 0.5], [3.5, 0.5], [3.5, 2.5], [0.5, 2.5]]).gridLines()
        let across = lines.filter { abs($0.a.y - $0.b.y) < 1e-9 }, down = lines.filter { abs($0.a.x - $0.b.x) < 1e-9 }
        #expect(down.map(\.a.x) == [1, 2, 3])
        #expect(across.map(\.a.y) == [1, 2])
        #expect(across.allSatisfy { abs($0.length - 3) < 0.11 })
    }

    @Test func linesStopWhereTheFloorDoes() {
        // An L: the line at y = 3 only runs along its foot, and the one at x = 3 only up to the notch.
        let lines = plan([[0, 0], [2, 0], [2, 2.5], [5, 2.5], [5, 4], [0, 4]]).gridLines()
        for l in lines {
            for t in [0.02, 0.5, 0.98] { #expect(!(l.a + (l.b - l.a) * t).isInNotch) }
        }
        #expect(lines.contains { abs($0.a.y - 1) < 1e-9 && $0.length < 2.1 })
        #expect(lines.contains { abs($0.a.y - 3) < 1e-9 && $0.length > 4.8 })
    }

    @Test func separateRoomsGetSeparateLines() {
        let lines = plan([[0, 0], [2, 0], [2, 1.5], [0, 1.5]], [[4, 0], [6, 0], [6, 1.5], [4, 1.5]]).gridLines()
        #expect(lines.filter { abs($0.a.y - 1) < 1e-9 && abs($0.b.y - 1) < 1e-9 }.count == 2)
    }

    @Test func nothingWithoutAPlan() { #expect(FloorPlan().gridLines().isEmpty) }
}

private extension PlanPoint {
    var isInNotch: Bool { x > 2.1 && y < 2.4 }
}

@Suite struct ScanProjectionTests {
    let plan = Fixtures.twoRoomPlan()

    @Test func wallsBecomeSegmentsWithCorrectEnds() throws {
        #expect(plan.walls.count == 5)
        let south = try #require(plan.walls.first { $0.segment.length.isClose(to: 8, within: 1e-9) && abs($0.segment.a.y) < 1e-9 })
        let xs = [south.segment.a.x, south.segment.b.x].sorted()
        #expect(xs[0].isClose(to: 0, within: 1e-9) && xs[1].isClose(to: 8, within: 1e-9))
        #expect(south.height == 2.5)
    }

    @Test func sharedWallIsInteriorOuterWallsAreExterior() throws {
        let shared = try #require(plan.walls.first { $0.id == Fixtures.sharedWallID })
        #expect(!shared.isExterior)
        #expect(plan.walls.filter(\.isExterior).count == 4)
    }

    @Test func doorAttachesToParentWall() throws {
        let door = try #require(plan.openings.first)
        #expect(door.kind == .door)
        #expect(door.wallID == Fixtures.sharedWallID)
        #expect(door.segment.length.isClose(to: 1, within: 1e-9))
        #expect(door.sillHeight.isClose(to: 0, within: 1e-9))
    }

    @Test func roomsAreNamedFromSectionsAndNumbered() {
        #expect(plan.rooms.map(\.name).sorted() == ["Bedroom 1", "Bedroom 2"])
        #expect(plan.rooms.allSatisfy { $0.area.isClose(to: 16, within: 1e-9) })
    }

    @Test func objectsBecomeFootprints() throws {
        let tv = try #require(plan.objects.first)
        #expect(tv.category == "television")
        #expect(tv.size.x.isClose(to: 1.2, within: 1e-9))
        #expect(tv.center == PlanPoint(0.3, 2))
        #expect(tv.bottom.isClose(to: 0.45, within: 1e-9))
    }

    @Test func rectangularFloorWithoutCorners() {
        // Identity transform: the local XY reading is edge-on, so the XZ fallback applies.
        let s = ScanSurface(category: .floor, transform: .identity, dimensions: [4, 2, 0])
        #expect(ScanProjection.floorPolygon(of: s).area.isClose(to: 8, within: 1e-9))
    }

    @Test func floorLaidFlatByItsTransform() throws {
        // Rotation of −90° about X: local Y → world Z, so the local XY plane is the floor.
        let t = Transform4(c0: [1, 0, 0, 0], c1: [0, 0, 1, 0], c2: [0, -1, 0, 0], c3: [5, 0, 3, 1])
        let s = ScanSurface(category: .floor, transform: t, dimensions: [4, 2, 0])
        let poly = ScanProjection.floorPolygon(of: s)
        #expect(poly.area.isClose(to: 8, within: 1e-9))
        let b = try #require(poly.bounds)
        #expect(b.min == PlanPoint(3, 2) && b.max == PlanPoint(7, 4))
    }
}
