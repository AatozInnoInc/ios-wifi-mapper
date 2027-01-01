import Foundation

/// What a wall is made of, which sets how much Wi-Fi signal it absorbs.
/// Values are typical 2.4/5 GHz single-wall losses; the propagation fitter scales them to the building.
public enum WallMaterial: String, Codable, CaseIterable, Sendable {
    case drywall, wood, glass, brick, concrete, metal

    public var attenuationDB: Double {
        switch self {
        case .drywall: 3
        case .wood: 4
        case .glass: 3
        case .brick: 8
        case .concrete: 12
        case .metal: 20
        }
    }

    /// Loss relative to drywall. The propagation model fits "dB per drywall-equivalent wall".
    public var relativeLoss: Double { attenuationDB / WallMaterial.drywall.attenuationDB }

    public var displayName: String {
        switch self {
        case .drywall: "Drywall"
        case .wood: "Wood"
        case .glass: "Glass"
        case .brick: "Brick"
        case .concrete: "Concrete"
        case .metal: "Metal"
        }
    }
}

public struct Wall: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var segment: Segment
    public var height: Double
    public var material: WallMaterial
    public var isExterior: Bool

    public init(id: UUID = UUID(), segment: Segment, height: Double = 2.5,
                material: WallMaterial = .drywall, isExterior: Bool = false) {
        self.id = id
        self.segment = segment
        self.height = height
        self.material = material
        self.isExterior = isExterior
    }
}

public struct Opening: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case door, window, opening }

    public var id: UUID
    public var kind: Kind
    public var segment: Segment
    public var wallID: UUID?
    /// Bottom height above the floor, in metres (windows sit higher than doors).
    public var sillHeight: Double
    public var height: Double

    public init(id: UUID = UUID(), kind: Kind, segment: Segment, wallID: UUID? = nil,
                sillHeight: Double = 0, height: Double = 2.0) {
        self.id = id
        self.kind = kind
        self.segment = segment
        self.wallID = wallID
        self.sillHeight = sillHeight
        self.height = height
    }

    /// Doors and openings let a signal path pass without charging the wall's loss. Windows don't.
    public var isPassable: Bool { kind != .window }
}

public struct ObjectFootprint: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// RoomPlan object category raw value, e.g. "television", "refrigerator", "storage".
    public var category: String
    public var center: PlanPoint
    /// Width (along `angle`) and depth, in metres.
    public var size: PlanPoint
    public var angle: Double
    public var height: Double
    public var bottom: Double

    public init(id: UUID = UUID(), category: String, center: PlanPoint, size: PlanPoint,
                angle: Double = 0, height: Double = 1, bottom: Double = 0) {
        self.id = id
        self.category = category
        self.center = center
        self.size = size
        self.angle = angle
        self.height = height
        self.bottom = bottom
    }

    public var corners: [PlanPoint] {
        let u = PlanPoint(cos(angle), sin(angle))
        let v = u.perpendicular
        let hw = size.x / 2, hd = size.y / 2
        return [center - u * hw - v * hd, center + u * hw - v * hd,
                center + u * hw + v * hd, center - u * hw + v * hd]
    }

    public var polygon: Polygon { Polygon(corners) }
}

public struct Room: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Display name, e.g. "Kitchen" or "Bedroom 2".
    public var name: String
    public var polygon: Polygon

    public init(id: UUID = UUID(), name: String, polygon: Polygon) {
        self.id = id
        self.name = name
        self.polygon = polygon
    }

    public var area: Double { polygon.area }
}

/// A floor-plan image the user imported and calibrated, for surveys without a scan.
public struct BackgroundImage: Codable, Hashable, Sendable {
    public var filename: String
    public var pixelSize: PlanPoint
    public var metresPerPixel: Double
    /// The pixel that maps to plan origin (0, 0).
    public var originPixel: PlanPoint

    public init(filename: String, pixelSize: PlanPoint, metresPerPixel: Double, originPixel: PlanPoint = .zero) {
        self.filename = filename
        self.pixelSize = pixelSize
        self.metresPerPixel = metresPerPixel
        self.originPixel = originPixel
    }

    /// Calibrates from two pixels the user tapped and the real distance between them.
    public static func calibrated(filename: String, pixelSize: PlanPoint,
                                  pixelA: PlanPoint, pixelB: PlanPoint, distanceMetres: Double) -> BackgroundImage? {
        let pixels = pixelA.distance(to: pixelB)
        guard pixels > 0, distanceMetres > 0 else { return nil }
        return BackgroundImage(filename: filename, pixelSize: pixelSize,
                               metresPerPixel: distanceMetres / pixels, originPixel: .zero)
    }

    public func planPoint(forPixel p: PlanPoint) -> PlanPoint { (p - originPixel) * metresPerPixel }
    public func pixel(for p: PlanPoint) -> PlanPoint { p / metresPerPixel + originPixel }
    public var planBounds: Rect {
        Rect(min: planPoint(forPixel: .zero), max: planPoint(forPixel: pixelSize))
    }
}

public struct FloorPlan: Codable, Hashable, Sendable {
    public var walls: [Wall]
    public var openings: [Opening]
    public var objects: [ObjectFootprint]
    public var rooms: [Room]
    public var background: BackgroundImage?

    public init(walls: [Wall] = [], openings: [Opening] = [], objects: [ObjectFootprint] = [],
                rooms: [Room] = [], background: BackgroundImage? = nil) {
        self.walls = walls
        self.openings = openings
        self.objects = objects
        self.rooms = rooms
        self.background = background
    }

    public var isEmpty: Bool { walls.isEmpty && rooms.isEmpty && background == nil }

    /// Everything drawn on the plan, padded a little.
    public var bounds: Rect? {
        var pts: [PlanPoint] = walls.flatMap { [$0.segment.a, $0.segment.b] }
        pts += rooms.flatMap(\.polygon.points)
        pts += objects.flatMap(\.corners)
        var r = Rect(enclosing: pts)
        if let bg = background?.planBounds { r = r.map { $0.union(bg) } ?? bg }
        return r
    }

    public var totalArea: Double { rooms.reduce(0) { $0 + $1.area } }

    /// Whether a point is on the floor: inside a room, or (with no rooms) inside the walls' hull or image.
    public func isOnFloor(_ p: PlanPoint) -> Bool {
        if !rooms.isEmpty { return rooms.contains { $0.polygon.contains(p) } }
        if walls.count >= 3 {
            return Polygon(convexHull(walls.flatMap { [$0.segment.a, $0.segment.b] })).contains(p)
        }
        if let bg = background { return bg.planBounds.contains(p) }
        return true
    }

    /// The floor polygon used to mask heatmaps and limit placement searches.
    public var floorPolygons: [Polygon] {
        if !rooms.isEmpty { return rooms.map(\.polygon) }
        if walls.count >= 3 { return [Polygon(convexHull(walls.flatMap { [$0.segment.a, $0.segment.b] }))] }
        if let bg = background?.planBounds {
            return [Polygon([bg.min, PlanPoint(bg.max.x, bg.min.y), bg.max, PlanPoint(bg.min.x, bg.max.y)])]
        }
        return []
    }

    /// Lines every `spacing` metres both ways, kept to the floor, for drawing a grid on it. Empty without a plan.
    public func gridLines(spacing: Double = 1) -> [Segment] {
        guard let b = bounds, spacing > 0 else { return [] }
        let polygons = floorPolygons
        let step = 0.05
        /// The stretches of one line that are on the floor.
        func stretches(from start: PlanPoint, along direction: PlanPoint, length: Double) -> [Segment] {
            var out: [Segment] = [], begin: Double?
            for i in 0...Int((length / step).rounded(.up)) + 1 {
                let t = Double(i) * step
                let inside = t <= length && polygons.contains { $0.contains(start + direction * t) }
                if inside, begin == nil { begin = t }
                if !inside, let from = begin {
                    if t - step - from > step { out.append(Segment(start + direction * from, start + direction * (t - step))) }
                    begin = nil
                }
            }
            return out
        }
        func marks(_ low: Double, _ high: Double) -> [Double] {
            stride(from: (low / spacing).rounded(.up) * spacing, through: high, by: spacing).map { $0 }
        }
        return marks(b.min.x, b.max.x).flatMap { stretches(from: PlanPoint($0, b.min.y), along: PlanPoint(0, 1), length: b.height) }
            + marks(b.min.y, b.max.y).flatMap { stretches(from: PlanPoint(b.min.x, $0), along: PlanPoint(1, 0), length: b.width) }
    }

    public func room(containing p: PlanPoint) -> Room? {
        rooms.first { $0.polygon.contains(p) }
    }

    /// Walls a straight signal path crosses, skipping crossings that go through a door or opening.
    public func wallsCrossed(from p: PlanPoint, to q: PlanPoint) -> [Wall] {
        let path = Segment(p, q)
        return walls.filter { wall in
            guard let hit = intersection(path, wall.segment) else { return false }
            let passable = openings.contains { o in
                o.isPassable && (o.wallID == nil || o.wallID == wall.id) && o.segment.distance(to: hit) < 0.05
            }
            return !passable
        }
    }

    /// Wall loss between two points in drywall-equivalent walls (a brick wall counts as about 2.7).
    public func wallLossUnits(from p: PlanPoint, to q: PlanPoint) -> Double {
        wallsCrossed(from: p, to: q).reduce(0) { $0 + $1.material.relativeLoss }
    }

    /// The angle (radians) that squares the plan up with the screen: the length-weighted dominant
    /// wall direction, folded into [-π/4, π/4).
    public var dominantAngle: Double {
        var s = 0.0, c = 0.0
        for w in walls {
            let l = w.segment.length
            let t = w.segment.angle * 4
            s += l * sin(t)
            c += l * cos(t)
        }
        guard s != 0 || c != 0 else { return 0 }
        return atan2(s, c) / 4
    }

    /// Flags walls with open floor on only one side. Each side is probed 25 cm from the wall's midpoint.
    public mutating func markExteriorWalls() {
        let polys = floorPolygons
        guard !polys.isEmpty else { return }
        func onFloor(_ p: PlanPoint) -> Bool { polys.contains { $0.contains(p) } }
        for i in walls.indices {
            let seg = walls[i].segment
            let n = seg.normal * 0.25
            let left = onFloor(seg.midpoint + n)
            let right = onFloor(seg.midpoint - n)
            walls[i].isExterior = left != right || (!left && !right)
        }
    }

    /// Builds a plan from a closed outline the user traced in AR (the non-LiDAR fallback).
    public static func traced(outline: [PlanPoint], height: Double = 2.5, roomName: String = "Room") -> FloorPlan {
        let poly = Polygon(outline)
        var plan = FloorPlan(walls: poly.edges.map { Wall(segment: $0, height: height, isExterior: true) },
                             rooms: outline.count >= 3 ? [Room(name: roomName, polygon: poly)] : [])
        plan.markExteriorWalls()
        return plan
    }
}

/// Where two segments cross, if they do.
func intersection(_ s1: Segment, _ s2: Segment) -> PlanPoint? {
    let r = s1.b - s1.a
    let s = s2.b - s2.a
    let denom = cross(r, s)
    if abs(denom) < 1e-12 { return nil }
    let qp = s2.a - s1.a
    let t = cross(qp, s) / denom
    let u = cross(qp, r) / denom
    guard t >= 0, t <= 1, u >= 0, u <= 1 else { return nil }
    return s1.point(at: t)
}
