import Foundation

/// A regular grid of values over the floor plan. Row 0 is at `origin.y` (minimum Z), so drawing rows
/// top-to-bottom gives a top-down view with X to the right.
public struct HeatmapGrid<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var origin: PlanPoint
    public var cellSize: Double
    public var columns: Int
    public var rows: Int
    /// Row-major; nil where the cell is off the floor or too far from any sample to say.
    public var values: [Value?]

    public init(origin: PlanPoint, cellSize: Double, columns: Int, rows: Int, values: [Value?]) {
        precondition(values.count == columns * rows)
        self.origin = origin
        self.cellSize = cellSize
        self.columns = columns
        self.rows = rows
        self.values = values
    }

    public func center(column c: Int, row r: Int) -> PlanPoint {
        origin + PlanPoint((Double(c) + 0.5) * cellSize, (Double(r) + 0.5) * cellSize)
    }

    public subscript(column c: Int, row r: Int) -> Value? {
        get { values[r * columns + c] }
        set { values[r * columns + c] = newValue }
    }

    public func value(at p: PlanPoint) -> Value? {
        let c = Int(((p.x - origin.x) / cellSize).rounded(.down))
        let r = Int(((p.y - origin.y) / cellSize).rounded(.down))
        guard c >= 0, c < columns, r >= 0, r < rows else { return nil }
        return self[column: c, row: r]
    }

    public var definedValues: [Value] { values.compactMap { $0 } }
    public var bounds: Rect {
        Rect(min: origin, max: origin + PlanPoint(Double(columns), Double(rows)) * cellSize)
    }

    /// Calls `body` for every cell centre.
    func forEachCell(_ body: (Int, PlanPoint) -> Void) {
        for r in 0..<rows {
            for c in 0..<columns { body(r * columns + c, center(column: c, row: r)) }
        }
    }
}

public extension HeatmapGrid where Value == Double {
    /// Share of mapped cells meeting `threshold` (≥ when higher is better, ≤ otherwise).
    func fraction(meeting threshold: Double, higherIsBetter: Bool = true) -> Double? {
        let vs = definedValues
        guard !vs.isEmpty else { return nil }
        let ok = vs.filter { higherIsBetter ? $0 >= threshold : $0 <= threshold }.count
        return Double(ok) / Double(vs.count)
    }

    /// `after - before`, cell by cell, where both are defined. Grids must share geometry.
    static func difference(after: HeatmapGrid<Double>, before: HeatmapGrid<Double>) -> HeatmapGrid<Double>? {
        guard after.columns == before.columns, after.rows == before.rows,
              after.origin == before.origin, after.cellSize == before.cellSize else { return nil }
        let vals = zip(after.values, before.values).map { a, b -> Double? in
            guard let a, let b else { return nil }
            return a - b
        }
        return HeatmapGrid(origin: after.origin, cellSize: after.cellSize, columns: after.columns,
                           rows: after.rows, values: vals)
    }
}

public struct HeatmapOptions: Sendable {
    public var cellSize: Double
    /// IDW distance exponent.
    public var power: Double
    /// Weight multiplier per drywall-equivalent wall between a cell and a sample. Lower values stop
    /// readings from "leaking" through walls.
    public var wallFactor: Double
    /// Cells farther than this from every sample are left blank rather than guessed.
    public var maxDistance: Double
    /// Only the nearest samples contribute to a cell.
    public var neighbors: Int

    public init(cellSize: Double = 0.25, power: Double = 2, wallFactor: Double = 0.35,
                maxDistance: Double = 6, neighbors: Int = 12) {
        self.cellSize = cellSize
        self.power = power
        self.wallFactor = wallFactor
        self.maxDistance = maxDistance
        self.neighbors = neighbors
    }
}

public enum Heatmap {
    /// The grid that covers the plan (or, with no plan, the samples padded by 1 m), with cells off the
    /// floor masked out.
    static func frame(plan: FloorPlan, points: [PlanPoint], cellSize: Double) -> (origin: PlanPoint, cols: Int, rows: Int, onFloor: [Bool])? {
        let useMask = !plan.isEmpty
        guard let rect = (useMask ? plan.bounds : Rect(enclosing: points)?.insetBy(-1)) else { return nil }
        let cols = max(1, Int((rect.width / cellSize).rounded(.up)))
        let rows = max(1, Int((rect.height / cellSize).rounded(.up)))
        let polys = plan.floorPolygons
        var mask = [Bool](repeating: true, count: cols * rows)
        if useMask, !polys.isEmpty {
            for r in 0..<rows {
                for c in 0..<cols {
                    let p = rect.min + PlanPoint((Double(c) + 0.5) * cellSize, (Double(r) + 0.5) * cellSize)
                    mask[r * cols + c] = polys.contains { $0.contains(p) }
                }
            }
        }
        return (rect.min, cols, rows, mask)
    }

    /// Wall-aware inverse-distance weighting: weight = wallFactor^walls / dᵖ over the nearest samples.
    public static func interpolate(_ samples: [(point: PlanPoint, value: Double)], plan: FloorPlan,
                                   options: HeatmapOptions = HeatmapOptions()) -> HeatmapGrid<Double>? {
        guard !samples.isEmpty,
              let f = frame(plan: plan, points: samples.map(\.point), cellSize: options.cellSize) else { return nil }
        var grid = HeatmapGrid<Double>(origin: f.origin, cellSize: options.cellSize, columns: f.cols, rows: f.rows,
                                       values: Array(repeating: nil, count: f.cols * f.rows))
        let hasWalls = !plan.walls.isEmpty
        var values = grid.values
        grid.forEachCell { i, p in
            guard f.onFloor[i] else { return }
            var near = samples.map { (d: $0.point.distance(to: p), s: $0) }
            near.sort { $0.d < $1.d }
            guard let nearest = near.first, nearest.d <= options.maxDistance else { return }
            if nearest.d < 1e-6 {
                values[i] = nearest.s.value
                return
            }
            var wsum = 0.0, vsum = 0.0
            for (d, s) in near.prefix(options.neighbors) {
                var w = 1 / pow(max(d, 0.1), options.power)
                if hasWalls {
                    let walls = plan.wallLossUnits(from: p, to: s.point)
                    if walls > 0 { w *= pow(options.wallFactor, walls) }
                }
                wsum += w
                vsum += w * s.value
            }
            values[i] = wsum > 0 ? vsum / wsum : nil
        }
        grid.values = values
        return grid
    }

    /// For categorical maps (which AP or band each spot uses): each cell takes the label of the nearest
    /// sample it can "see", counting each wall as `wallPenalty` metres of extra distance.
    public static func nearestLabel(_ samples: [(point: PlanPoint, label: String)], plan: FloorPlan,
                                    cellSize: Double = 0.25, maxDistance: Double = 6,
                                    wallPenalty: Double = 2) -> HeatmapGrid<String>? {
        guard !samples.isEmpty,
              let f = frame(plan: plan, points: samples.map(\.point), cellSize: cellSize) else { return nil }
        var grid = HeatmapGrid<String>(origin: f.origin, cellSize: cellSize, columns: f.cols, rows: f.rows,
                                       values: Array(repeating: nil, count: f.cols * f.rows))
        var values = grid.values
        grid.forEachCell { i, p in
            guard f.onFloor[i] else { return }
            var best: (cost: Double, label: String)?
            for s in samples {
                let d = s.point.distance(to: p)
                guard d <= maxDistance else { continue }
                let cost = d + (plan.walls.isEmpty ? 0 : plan.wallLossUnits(from: p, to: s.point) * wallPenalty)
                if best == nil || cost < best!.cost { best = (cost, s.label) }
            }
            values[i] = best?.label
        }
        grid.values = values
        return grid
    }

    /// The on-floor spot farthest from every sample: where to test next. Nil once every spot is within
    /// `goodEnough` metres of a sample.
    public static func nextSuggestedPoint(plan: FloorPlan, sampled: [PlanPoint], step: Double = 0.5,
                                          goodEnough: Double = 3) -> PlanPoint? {
        guard let rect = plan.bounds else { return nil }
        var best: (d: Double, p: PlanPoint)?
        var y = rect.min.y + step / 2
        while y < rect.max.y {
            var x = rect.min.x + step / 2
            while x < rect.max.x {
                let p = PlanPoint(x, y)
                if plan.isOnFloor(p) {
                    let d = sampled.map { $0.distance(to: p) }.min() ?? .infinity
                    if best == nil || d > best!.d { best = (d, p) }
                }
                x += step
            }
            y += step
        }
        guard let best, best.d > goodEnough else { return nil }
        return best.p
    }
}

public struct RGBA: Codable, Hashable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8, a: UInt8

    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var hex: String {
        "#" + [r, g, b].map { String(format: "%02X", Int($0)) }.joined()
    }
}

public struct ColorRamp: Sendable {
    public var stops: [(t: Double, color: RGBA)]

    public init(stops: [(t: Double, color: RGBA)]) { self.stops = stops.sorted { $0.t < $1.t } }

    /// Red (worst) → orange → yellow → green (best).
    public static let quality = ColorRamp(stops: [
        (0.0, RGBA(215, 48, 39)), (0.3, RGBA(244, 109, 67)), (0.5, RGBA(253, 205, 80)),
        (0.7, RGBA(166, 217, 106)), (1.0, RGBA(26, 152, 80)),
    ])

    /// Blue (worse) ↔ grey (no change) ↔ green (better), for before/after differences.
    public static let difference = ColorRamp(stops: [
        (0.0, RGBA(43, 89, 195)), (0.5, RGBA(220, 220, 220)), (1.0, RGBA(26, 152, 80)),
    ])

    public func color(at t: Double) -> RGBA {
        let t = max(0, min(1, t.isFinite ? t : 0))
        guard let first = stops.first else { return RGBA(0, 0, 0, 0) }
        if t <= first.t { return first.color }
        for (lo, hi) in zip(stops, stops.dropFirst()) where t <= hi.t {
            let f = (t - lo.t) / max(hi.t - lo.t, 1e-12)
            func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * f).rounded()) }
            return RGBA(mix(lo.color.r, hi.color.r), mix(lo.color.g, hi.color.g),
                        mix(lo.color.b, hi.color.b), mix(lo.color.a, hi.color.a))
        }
        return stops.last!.color
    }
}

public extension Metric {
    /// 0 (worst) … 1 (best) for colouring.
    func normalized(_ v: Double) -> Double {
        var (lo, hi) = colorRange
        var x = v
        if isLogScale {
            x = log10(max(v, 0.01))
            lo = log10(lo)
            hi = log10(hi)
        }
        return max(0, min(1, (x - lo) / (hi - lo)))
    }
}

public enum HeatmapRaster {
    /// RGBA bytes, row-major, one pixel per cell; blank cells are transparent.
    public static func rgba(_ grid: HeatmapGrid<Double>, ramp: ColorRamp = .quality, alpha: UInt8 = 200,
                            normalize: (Double) -> Double) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: grid.columns * grid.rows * 4)
        for (i, v) in grid.values.enumerated() {
            guard let v else { continue }
            let c = ramp.color(at: normalize(v))
            out[i * 4] = c.r
            out[i * 4 + 1] = c.g
            out[i * 4 + 2] = c.b
            out[i * 4 + 3] = alpha
        }
        return out
    }

    /// Distinct colours for categorical maps (APs, bands), in a stable order.
    public static let categorical: [RGBA] = [
        RGBA(31, 119, 180), RGBA(255, 127, 14), RGBA(44, 160, 44), RGBA(214, 39, 40), RGBA(148, 103, 189),
        RGBA(140, 86, 75), RGBA(227, 119, 194), RGBA(127, 127, 127), RGBA(188, 189, 34), RGBA(23, 190, 207),
    ]

    public static func rgba(_ grid: HeatmapGrid<String>, palette: [String: RGBA], alpha: UInt8 = 170) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: grid.columns * grid.rows * 4)
        for (i, v) in grid.values.enumerated() {
            guard let v, let c = palette[v] else { continue }
            out[i * 4] = c.r
            out[i * 4 + 1] = c.g
            out[i * 4 + 2] = c.b
            out[i * 4 + 3] = alpha
        }
        return out
    }

    /// Assigns palette colours to labels in sorted order so the same AP keeps its colour.
    public static func palette(for labels: some Sequence<String>) -> [String: RGBA] {
        var out: [String: RGBA] = [:]
        for (i, l) in Set(labels).sorted().enumerated() { out[l] = categorical[i % categorical.count] }
        return out
    }
}
