import Foundation

/// Multi-wall log-distance path loss: RSSI(d) = P₀ − 10·n·log₁₀(d) − L_w·W, where d is in metres (≥ 0.5),
/// W is the drywall-equivalent wall count on the straight path, and P₀ is the RSSI at 1 m.
public struct PathLossModel: Codable, Hashable, Sendable {
    public var p0: Double
    public var exponent: Double
    public var wallLossDB: Double

    public init(p0: Double, exponent: Double, wallLossDB: Double) {
        self.p0 = p0
        self.exponent = exponent
        self.wallLossDB = wallLossDB
    }

    /// A typical home router, used until there are enough measurements to fit one.
    public static let typical = PathLossModel(p0: -38, exponent: 3.0, wallLossDB: 4)
    public static let minDistance = 0.5
    public static let exponentRange = 1.6...6.0
    public static let wallLossRange = 0.0...15.0

    public func predict(distance d: Double, wallUnits: Double) -> Double {
        p0 - 10 * exponent * log10(max(d, Self.minDistance)) - wallLossDB * wallUnits
    }

    public func predict(at p: PlanPoint, from ap: PlanPoint, plan: FloorPlan) -> Double {
        predict(distance: p.distance(to: ap), wallUnits: plan.walls.isEmpty ? 0 : plan.wallLossUnits(from: ap, to: p))
    }
}

public struct PathLossFit: Codable, Hashable, Sendable {
    public var model: PathLossModel
    /// Root-mean-square error of the fit, in dB.
    public var rmsError: Double
    public var sampleCount: Int
}

public enum PathLossFitter {
    /// Least-squares fit of P₀, n and L_w for an AP at a known spot. Falls back to fixing parameters that
    /// can't be fitted (e.g. no walls between AP and samples) or land outside physical ranges.
    public static func fit(ap: PlanPoint, samples: [(point: PlanPoint, rssi: Double)], plan: FloorPlan) -> PathLossFit? {
        let rows = samples.map { s -> (x: Double, w: Double, y: Double) in
            (-10 * log10(max(s.point.distance(to: ap), PathLossModel.minDistance)),
             plan.walls.isEmpty ? 0 : plan.wallLossUnits(from: ap, to: s.point), s.rssi)
        }
        return fit(rows: rows)
    }

    /// `x` = −10·log₁₀(d), `w` = wall units, `y` = RSSI.
    static func fit(rows: [(x: Double, w: Double, y: Double)]) -> PathLossFit? {
        guard rows.count >= 3 else { return nil }
        let xs = rows.map(\.x), ws = rows.map(\.w)
        let distanceSpread = (xs.max() ?? 0) - (xs.min() ?? 0)
        let wallSpread = (ws.max() ?? 0) - (ws.min() ?? 0)
        guard distanceSpread > 1 else { return nil } // all samples about the same distance away

        var p0: Double, n: Double, lw: Double
        if wallSpread > 0.5, let b = solveLeastSquares(rows.map { [1, $0.x, -$0.w] }, rows.map(\.y)) {
            (p0, n, lw) = (b[0], b[1], b[2])
        } else {
            lw = PathLossModel.typical.wallLossDB
            guard let b = solveLeastSquares(rows.map { [1, $0.x] }, rows.map { $0.y + lw * $0.w }) else { return nil }
            (p0, n) = (b[0], b[1])
        }

        if !PathLossModel.wallLossRange.contains(lw) {
            lw = min(max(lw, PathLossModel.wallLossRange.lowerBound), PathLossModel.wallLossRange.upperBound)
            guard let b = solveLeastSquares(rows.map { [1, $0.x] }, rows.map { $0.y + lw * $0.w }) else { return nil }
            (p0, n) = (b[0], b[1])
        }
        if !PathLossModel.exponentRange.contains(n) {
            n = min(max(n, PathLossModel.exponentRange.lowerBound), PathLossModel.exponentRange.upperBound)
            if wallSpread > 0.5, let b = solveLeastSquares(rows.map { [1, -$0.w] }, rows.map { $0.y - n * $0.x }) {
                (p0, lw) = (b[0], min(max(b[1], PathLossModel.wallLossRange.lowerBound), PathLossModel.wallLossRange.upperBound))
            }
            p0 = rows.reduce(0) { $0 + ($1.y - n * $1.x + lw * $1.w) } / Double(rows.count)
        }

        let model = PathLossModel(p0: p0, exponent: n, wallLossDB: lw)
        let sse = rows.reduce(0.0) { acc, r in
            let e = r.y - (p0 + n * r.x - lw * r.w)
            return acc + e * e
        }
        return PathLossFit(model: model, rmsError: (sse / Double(rows.count)).squareRoot(), sampleCount: rows.count)
    }

    /// Solves min‖Aβ − y‖ through the normal equations with partial pivoting. Fine for 2–3 parameters.
    static func solveLeastSquares(_ a: [[Double]], _ y: [Double]) -> [Double]? {
        guard let k = a.first?.count, k > 0, a.count >= k else { return nil }
        var m = [[Double]](repeating: [Double](repeating: 0, count: k + 1), count: k)
        for (row, yi) in zip(a, y) {
            for i in 0..<k {
                for j in 0..<k { m[i][j] += row[i] * row[j] }
                m[i][k] += row[i] * yi
            }
        }
        for col in 0..<k {
            guard let pivot = (col..<k).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }),
                  abs(m[pivot][col]) > 1e-9 else { return nil }
            m.swapAt(col, pivot)
            for r in 0..<k where r != col {
                let f = m[r][col] / m[col][col]
                for c in col...k { m[r][c] -= f * m[col][c] }
            }
        }
        return (0..<k).map { m[$0][k] / m[$0][$0] }
    }
}

public struct EstimatedAccessPoint: Codable, Hashable, Sendable {
    public var position: PlanPoint
    public var bssids: [String]
    public var fit: PathLossFit
}

public enum APLocator {
    /// Finds where an AP most likely is: the spot whose fitted path-loss model explains the samples best.
    /// Coarse grid first, then a finer pass around the winner.
    public static func locate(samples: [(point: PlanPoint, rssi: Double)], plan: FloorPlan,
                              step: Double = 0.5) -> (position: PlanPoint, fit: PathLossFit)? {
        guard samples.count >= 4 else { return nil }
        let rssis = samples.map(\.rssi)
        guard (rssis.max() ?? 0) - (rssis.min() ?? 0) >= 6 else { return nil } // too flat to triangulate

        let searchRect: Rect
        if let b = plan.bounds, !plan.isEmpty {
            searchRect = b
        } else if let b = Rect(enclosing: samples.map(\.point)) {
            searchRect = b.insetBy(-3)
        } else {
            return nil
        }

        func evaluate(_ p: PlanPoint) -> PathLossFit? { PathLossFitter.fit(ap: p, samples: samples, plan: plan) }

        var best: (p: PlanPoint, fit: PathLossFit)?
        func consider(_ p: PlanPoint) {
            guard let f = evaluate(p) else { return }
            if best == nil || f.rmsError < best!.fit.rmsError { best = (p, f) }
        }

        var y = searchRect.min.y
        while y <= searchRect.max.y {
            var x = searchRect.min.x
            while x <= searchRect.max.x {
                let p = PlanPoint(x, y)
                if plan.isEmpty || plan.isOnFloor(p) { consider(p) }
                x += step
            }
            y += step
        }
        guard let coarse = best else { return nil }
        let fine = step / 4
        for dy in stride(from: -step, through: step, by: fine) {
            for dx in stride(from: -step, through: step, by: fine) {
                consider(coarse.p + PlanPoint(dx, dy))
            }
        }
        return best.map { ($0.p, $0.fit) }
    }

    /// Locates every AP the samples saw. Samples are grouped by BSSID; groups that land within 1.5 m of
    /// each other, or whose BSSIDs share the first five octets (one AP's 2.4/5/6 GHz radios), are merged.
    public static func locateAll(_ samples: [SurveySample], plan: FloorPlan) -> [EstimatedAccessPoint] {
        var groups: [String: [(point: PlanPoint, rssi: Double)]] = [:]
        for s in samples {
            guard let sig = s.signal, sig.source == .measured, let rssi = sig.rssi, let bssid = sig.bssid else { continue }
            groups[bssid, default: []].append((s.planPoint, Double(rssi)))
        }
        var found: [EstimatedAccessPoint] = []
        for (bssid, pts) in groups.sorted(by: { $0.key < $1.key }) {
            guard let r = locate(samples: pts, plan: plan) else { continue }
            if let i = found.firstIndex(where: { sameDevice($0.bssids, bssid) || $0.position.distance(to: r.position) < 1.5 }) {
                found[i].bssids.append(bssid)
                if r.fit.sampleCount > found[i].fit.sampleCount {
                    found[i].position = r.position
                    found[i].fit = r.fit
                }
            } else {
                found.append(EstimatedAccessPoint(position: r.position, bssids: [bssid], fit: r.fit))
            }
        }
        return found
    }

    static func sameDevice(_ known: [String], _ bssid: String) -> Bool {
        let prefix = bssid.split(separator: ":").prefix(5)
        return known.contains { $0.split(separator: ":").prefix(5) == prefix && prefix.count == 5 }
    }
}

public struct PlacementResult: Codable, Hashable, Sendable {
    public var position: PlanPoint
    /// Share of the floor at or above the threshold, 0–1.
    public var coverage: Double
    public var meanRSSI: Double
}

public enum PlacementOptimizer {
    /// On-floor points spaced `step` apart.
    public static func floorPoints(_ plan: FloorPlan, step: Double) -> [PlanPoint] {
        guard let r = plan.bounds else { return [] }
        var out: [PlanPoint] = []
        var y = r.min.y + step / 2
        while y < r.max.y {
            var x = r.min.x + step / 2
            while x < r.max.x {
                let p = PlanPoint(x, y)
                if plan.isOnFloor(p) { out.append(p) }
                x += step
            }
            y += step
        }
        return out
    }

    /// Predicted RSSI at each point from the strongest of the given APs.
    public static func predict(_ points: [PlanPoint], aps: [PlanPoint], model: PathLossModel, plan: FloorPlan) -> [Double] {
        points.map { p in aps.map { model.predict(at: p, from: $0, plan: plan) }.max() ?? -100 }
    }

    static func score(_ rssi: [Double], threshold: Double) -> (coverage: Double, mean: Double) {
        guard !rssi.isEmpty else { return (0, -100) }
        let covered = rssi.filter { $0 >= threshold }.count
        return (Double(covered) / Double(rssi.count), rssi.reduce(0, +) / Double(rssi.count))
    }

    public static func coverage(aps: [PlanPoint], model: PathLossModel, plan: FloorPlan,
                                evalStep: Double = 0.75, threshold: Double = -67) -> PlacementResult? {
        let pts = floorPoints(plan, step: evalStep)
        guard !pts.isEmpty, let first = aps.first else { return nil }
        let s = score(predict(pts, aps: aps, model: model, plan: plan), threshold: threshold)
        return PlacementResult(position: first, coverage: s.coverage, meanRSSI: s.mean)
    }

    /// The single-router spot that covers the most floor at ≥ `threshold` (ties go to the higher mean).
    public static func bestSingle(model: PathLossModel, plan: FloorPlan, candidateStep: Double = 1.0,
                                  evalStep: Double = 0.75, threshold: Double = -67) -> PlacementResult? {
        let evalPts = floorPoints(plan, step: evalStep)
        var best: PlacementResult?
        for c in floorPoints(plan, step: candidateStep) {
            let s = score(predict(evalPts, aps: [c], model: model, plan: plan), threshold: threshold)
            if best == nil || s.coverage > best!.coverage + 1e-9
                || (abs(s.coverage - best!.coverage) <= 1e-9 && s.mean > best!.meanRSSI) {
                best = PlacementResult(position: c, coverage: s.coverage, meanRSSI: s.mean)
            }
        }
        return best
    }

    /// Where to add a mesh node next to `existing` APs. Candidates must still hear an existing AP at
    /// ≥ `backhaulMin`, or the node would have nothing good to relay.
    public static func bestAdditional(existing: [PlanPoint], model: PathLossModel, plan: FloorPlan,
                                      candidateStep: Double = 1.0, evalStep: Double = 0.75,
                                      threshold: Double = -67, backhaulMin: Double = -65) -> PlacementResult? {
        let evalPts = floorPoints(plan, step: evalStep)
        let base = predict(evalPts, aps: existing, model: model, plan: plan)
        var best: PlacementResult?
        for c in floorPoints(plan, step: candidateStep) {
            let backhaul = existing.map { model.predict(at: c, from: $0, plan: plan) }.max() ?? -100
            guard backhaul >= backhaulMin else { continue }
            let combined = zip(evalPts, base).map { p, b in max(b, model.predict(at: p, from: c, plan: plan)) }
            let s = score(combined, threshold: threshold)
            if best == nil || s.coverage > best!.coverage + 1e-9
                || (abs(s.coverage - best!.coverage) <= 1e-9 && s.mean > best!.meanRSSI) {
                best = PlacementResult(position: c, coverage: s.coverage, meanRSSI: s.mean)
            }
        }
        return best
    }

    /// A predicted RSSI heatmap for a hypothetical set of APs (the "what if I move the router" view).
    public static func predictedHeatmap(aps: [PlanPoint], model: PathLossModel, plan: FloorPlan,
                                        cellSize: Double = 0.25) -> HeatmapGrid<Double>? {
        guard !aps.isEmpty, let f = Heatmap.frame(plan: plan, points: aps, cellSize: cellSize) else { return nil }
        var grid = HeatmapGrid<Double>(origin: f.origin, cellSize: cellSize, columns: f.cols, rows: f.rows,
                                       values: Array(repeating: nil, count: f.cols * f.rows))
        var values = grid.values
        grid.forEachCell { i, p in
            guard f.onFloor[i] else { return }
            values[i] = aps.map { model.predict(at: p, from: $0, plan: plan) }.max()
        }
        grid.values = values
        return grid
    }
}
