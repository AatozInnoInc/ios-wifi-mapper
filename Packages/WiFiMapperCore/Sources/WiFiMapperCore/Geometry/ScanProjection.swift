import Foundation

/// A column-major 4×4 transform, mirroring `simd_float4x4` from RoomPlan without importing simd types
/// that differ between platforms.
public struct Transform4: Codable, Hashable, Sendable {
    public var c0: SIMD4<Double>
    public var c1: SIMD4<Double>
    public var c2: SIMD4<Double>
    public var c3: SIMD4<Double>

    public init(c0: SIMD4<Double>, c1: SIMD4<Double>, c2: SIMD4<Double>, c3: SIMD4<Double>) {
        self.c0 = c0
        self.c1 = c1
        self.c2 = c2
        self.c3 = c3
    }

    public static let identity = Transform4(c0: [1, 0, 0, 0], c1: [0, 1, 0, 0], c2: [0, 0, 1, 0], c3: [0, 0, 0, 1])

    /// A transform with a rotation about Y (yaw) and a translation, which is what RoomPlan walls use.
    public static func yaw(_ angle: Double, translation t: WorldPoint) -> Transform4 {
        let c = cos(angle), s = sin(angle)
        // Rotating +X by `angle` about +Y gives (cos, 0, -sin) in a right-handed frame.
        return Transform4(c0: [c, 0, -s, 0], c1: [0, 1, 0, 0], c2: [s, 0, c, 0], c3: [t.x, t.y, t.z, 1])
    }

    public var translation: WorldPoint { WorldPoint(c3.x, c3.y, c3.z) }
    public var xAxis: WorldPoint { WorldPoint(c0.x, c0.y, c0.z) }
    public var zAxis: WorldPoint { WorldPoint(c2.x, c2.y, c2.z) }

    public func apply(_ p: WorldPoint) -> WorldPoint {
        let v = c0 * p.x + c1 * p.y + c2 * p.z + c3
        return WorldPoint(v.x, v.y, v.z)
    }
}

/// One RoomPlan surface (`CapturedRoom.Surface`), reduced to what the plan needs.
public struct ScanSurface: Codable, Hashable, Sendable {
    public enum Category: String, Codable, Sendable { case wall, door, window, opening, floor }

    public var id: UUID
    public var category: Category
    public var transform: Transform4
    /// Width (x), height (y), depth (z) in metres.
    public var dimensions: WorldPoint
    /// Corners in the surface's local frame, for floors and non-rectangular walls.
    public var polygonCorners: [WorldPoint]
    public var parentID: UUID?

    public init(id: UUID = UUID(), category: Category, transform: Transform4, dimensions: WorldPoint,
                polygonCorners: [WorldPoint] = [], parentID: UUID? = nil) {
        self.id = id
        self.category = category
        self.transform = transform
        self.dimensions = dimensions
        self.polygonCorners = polygonCorners
        self.parentID = parentID
    }
}

/// One RoomPlan object (`CapturedRoom.Object`).
public struct ScanObject: Codable, Hashable, Sendable {
    public var id: UUID
    public var category: String
    public var transform: Transform4
    public var dimensions: WorldPoint

    public init(id: UUID = UUID(), category: String, transform: Transform4, dimensions: WorldPoint) {
        self.id = id
        self.category = category
        self.transform = transform
        self.dimensions = dimensions
    }
}

/// One RoomPlan section (`CapturedRoom.Section`): a labelled point inside a room.
public struct ScanSection: Codable, Hashable, Sendable {
    /// `CapturedRoom.Section.Label` raw value: bedroom, bathroom, diningRoom, kitchen, livingRoom, unidentified.
    public var label: String
    public var center: WorldPoint

    public init(label: String, center: WorldPoint) {
        self.label = label
        self.center = center
    }
}

public struct ScanInput: Codable, Hashable, Sendable {
    public var surfaces: [ScanSurface]
    public var objects: [ScanObject]
    public var sections: [ScanSection]

    public init(surfaces: [ScanSurface], objects: [ScanObject] = [], sections: [ScanSection] = []) {
        self.surfaces = surfaces
        self.objects = objects
        self.sections = sections
    }
}

public enum RoomLabel {
    public static func displayName(_ raw: String) -> String {
        switch raw {
        case "bedroom": "Bedroom"
        case "bathroom": "Bathroom"
        case "diningRoom": "Dining room"
        case "kitchen": "Kitchen"
        case "livingRoom": "Living room"
        default: "Room"
        }
    }
}

public enum ScanProjection {
    /// The 2D segment a wall-like surface covers on the floor: its centre ± its local X axis × half width.
    public static func segment(of s: ScanSurface) -> Segment {
        let c = s.transform.translation.planPoint
        let axis = s.transform.xAxis.planPoint.normalized
        let half = s.dimensions.x / 2
        return Segment(c - axis * half, c + axis * half)
    }

    /// A floor surface's outline in plan coordinates.
    ///
    /// Surfaces are planar in their local XY plane with the transform turning that plane horizontal. If a
    /// capture's floor comes out edge-on that way (zero area), its corners are read as local XZ instead,
    /// so either convention projects correctly. The M0 device spike confirms which RoomPlan uses.
    public static func floorPolygon(of s: ScanSurface) -> Polygon {
        let local: [WorldPoint]
        if s.polygonCorners.count >= 3 {
            local = s.polygonCorners
        } else {
            let hx = s.dimensions.x / 2, hy = s.dimensions.y / 2
            local = [[-hx, -hy, 0], [hx, -hy, 0], [hx, hy, 0], [-hx, hy, 0]]
        }
        let xy = Polygon(local.map { s.transform.apply($0).planPoint })
        if xy.area > 1e-6 { return xy }
        let xz = Polygon(local.map { s.transform.apply(WorldPoint($0.x, $0.z, $0.y)).planPoint })
        return xz.area > xy.area ? xz : xy
    }

    /// Projects a RoomPlan capture (one room or a merged `CapturedStructure`) onto the floor.
    public static func project(_ input: ScanInput) -> FloorPlan {
        var walls: [Wall] = []
        var openings: [Opening] = []
        var floors: [Polygon] = []
        var floorY: Double?

        for s in input.surfaces where s.category == .floor {
            floors.append(floorPolygon(of: s))
            floorY = min(floorY ?? s.transform.translation.y, s.transform.translation.y)
        }
        let baseY = floorY ?? input.surfaces.filter { $0.category == .wall }
            .map { $0.transform.translation.y - $0.dimensions.y / 2 }.min() ?? 0

        for s in input.surfaces {
            switch s.category {
            case .wall:
                walls.append(Wall(id: s.id, segment: segment(of: s), height: s.dimensions.y))
            case .door, .window, .opening:
                let kind: Opening.Kind = s.category == .door ? .door : s.category == .window ? .window : .opening
                let bottom = s.transform.translation.y - s.dimensions.y / 2 - baseY
                openings.append(Opening(id: s.id, kind: kind, segment: segment(of: s), wallID: s.parentID,
                                        sillHeight: max(0, bottom), height: s.dimensions.y))
            case .floor:
                break
            }
        }

        let objects = input.objects.map { o -> ObjectFootprint in
            let axis = o.transform.xAxis.planPoint
            let center = o.transform.translation
            return ObjectFootprint(id: o.id, category: o.category, center: center.planPoint,
                                   size: PlanPoint(o.dimensions.x, o.dimensions.z),
                                   angle: atan2(axis.y, axis.x), height: o.dimensions.y,
                                   bottom: max(0, center.y - o.dimensions.y / 2 - baseY))
        }

        // Name each floor polygon after the section inside it, numbering repeats ("Bedroom 2").
        var counts: [String: Int] = [:]
        var rooms: [Room] = []
        for (i, poly) in floors.enumerated() {
            let section = input.sections.first { poly.contains($0.center.planPoint) }
            let base = section.map { RoomLabel.displayName($0.label) } ?? "Room"
            counts[base, default: 0] += 1
            rooms.append(Room(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i)) ?? UUID(),
                              name: base, polygon: poly))
        }
        for base in counts.keys where counts[base, default: 0] > 1 {
            var n = 0
            for i in rooms.indices where rooms[i].name == base {
                n += 1
                rooms[i].name = "\(base) \(n)"
            }
        }

        var plan = FloorPlan(walls: walls, openings: openings, objects: objects, rooms: rooms)
        plan.markExteriorWalls()
        return plan
    }
}
