import Foundation

/// A point on the floor plan, in metres. Plan coordinates are the AR world's X and Z axes (Y is up).
public typealias PlanPoint = SIMD2<Double>
/// A point in the AR world, in metres (Y is up).
public typealias WorldPoint = SIMD3<Double>

public extension SIMD3 where Scalar == Double {
    /// Drops the height to get the floor-plan point (X, Z).
    var planPoint: PlanPoint { PlanPoint(x, z) }
}

public extension SIMD2 where Scalar == Double {
    var length: Double { (x * x + y * y).squareRoot() }
    func distance(to other: PlanPoint) -> Double { (self - other).length }
    var normalized: PlanPoint {
        let l = length
        return l > 0 ? self / l : self
    }
    /// Counter-clockwise perpendicular.
    var perpendicular: PlanPoint { PlanPoint(-y, x) }
}

@inline(__always)
func cross(_ a: PlanPoint, _ b: PlanPoint) -> Double { a.x * b.y - a.y * b.x }

@inline(__always)
func dot(_ a: PlanPoint, _ b: PlanPoint) -> Double { a.x * b.x + a.y * b.y }

public struct Segment: Codable, Hashable, Sendable {
    public var a: PlanPoint
    public var b: PlanPoint

    public init(_ a: PlanPoint, _ b: PlanPoint) {
        self.a = a
        self.b = b
    }

    public var length: Double { a.distance(to: b) }
    public var midpoint: PlanPoint { (a + b) / 2 }
    public var direction: PlanPoint { (b - a).normalized }
    /// Unit normal pointing to the left of a→b.
    public var normal: PlanPoint { direction.perpendicular }
    /// Orientation in radians in [0, π), so a wall and its reverse have the same angle.
    public var angle: Double {
        var t = atan2(b.y - a.y, b.x - a.x)
        if t < 0 { t += .pi }
        if t >= .pi { t -= .pi }
        return t
    }

    /// Whether two segments properly cross. Touching at an endpoint counts, collinear overlap doesn't:
    /// a signal path that grazes a wall's end shouldn't be charged a wall.
    public func intersects(_ other: Segment) -> Bool {
        let r = b - a
        let s = other.b - other.a
        let denom = cross(r, s)
        if abs(denom) < 1e-12 { return false }
        let qp = other.a - a
        let t = cross(qp, s) / denom
        let u = cross(qp, r) / denom
        return t >= 0 && t <= 1 && u >= 0 && u <= 1
    }

    public func distance(to p: PlanPoint) -> Double {
        let ab = b - a
        let len2 = dot(ab, ab)
        if len2 == 0 { return p.distance(to: a) }
        let t = max(0, min(1, dot(p - a, ab) / len2))
        return p.distance(to: a + ab * t)
    }

    /// The point along the segment at fraction `t` (0 = a, 1 = b).
    public func point(at t: Double) -> PlanPoint { a + (b - a) * t }
}

public struct Rect: Codable, Hashable, Sendable {
    public var min: PlanPoint
    public var max: PlanPoint

    public init(min: PlanPoint, max: PlanPoint) {
        self.min = min
        self.max = max
    }

    public init?(enclosing points: [PlanPoint]) {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points.dropFirst() {
            lo = PlanPoint(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = PlanPoint(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        self.init(min: lo, max: hi)
    }

    public var width: Double { max.x - min.x }
    public var height: Double { max.y - min.y }
    public var center: PlanPoint { (min + max) / 2 }

    public func insetBy(_ d: Double) -> Rect {
        Rect(min: min + PlanPoint(d, d), max: max - PlanPoint(d, d))
    }

    public func union(_ other: Rect) -> Rect {
        Rect(min: PlanPoint(Swift.min(min.x, other.min.x), Swift.min(min.y, other.min.y)),
             max: PlanPoint(Swift.max(max.x, other.max.x), Swift.max(max.y, other.max.y)))
    }

    public func contains(_ p: PlanPoint) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y
    }
}

public struct Polygon: Codable, Hashable, Sendable {
    public var points: [PlanPoint]

    public init(_ points: [PlanPoint]) { self.points = points }

    public var edges: [Segment] {
        guard points.count >= 2 else { return [] }
        return points.indices.map { Segment(points[$0], points[($0 + 1) % points.count]) }
    }

    /// Signed area (positive when counter-clockwise).
    public var signedArea: Double {
        guard points.count >= 3 else { return 0 }
        var s = 0.0
        for i in points.indices {
            s += cross(points[i], points[(i + 1) % points.count])
        }
        return s / 2
    }

    public var area: Double { abs(signedArea) }

    public var centroid: PlanPoint {
        let a = signedArea
        guard abs(a) > 1e-12 else {
            return points.isEmpty ? .zero : points.reduce(.zero, +) / Double(points.count)
        }
        var c = PlanPoint.zero
        for i in points.indices {
            let p = points[i], q = points[(i + 1) % points.count]
            c += (p + q) * cross(p, q)
        }
        return c / (6 * a)
    }

    public var bounds: Rect? { Rect(enclosing: points) }

    /// Even-odd ray casting.
    public func contains(_ p: PlanPoint) -> Bool {
        guard points.count >= 3 else { return false }
        var inside = false
        var j = points.count - 1
        for i in points.indices {
            let pi = points[i], pj = points[j]
            if (pi.y > p.y) != (pj.y > p.y) {
                let xCross = (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y) + pi.x
                if p.x < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    public var perimeter: Double { edges.reduce(0) { $0 + $1.length } }
}

/// Convex hull (Andrew's monotone chain), counter-clockwise, without collinear points.
public func convexHull(_ input: [PlanPoint]) -> [PlanPoint] {
    let pts = input.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    guard pts.count > 2 else { return pts }
    var lower: [PlanPoint] = []
    for p in pts {
        while lower.count >= 2, cross(lower[lower.count - 1] - lower[lower.count - 2], p - lower[lower.count - 2]) <= 0 {
            lower.removeLast()
        }
        lower.append(p)
    }
    var upper: [PlanPoint] = []
    for p in pts.reversed() {
        while upper.count >= 2, cross(upper[upper.count - 1] - upper[upper.count - 2], p - upper[upper.count - 2]) <= 0 {
            upper.removeLast()
        }
        upper.append(p)
    }
    return Array(lower.dropLast() + upper.dropLast())
}
