import Foundation

public enum LetterGrade: String, Codable, Comparable, CaseIterable, Sendable {
    case a = "A", b = "B", c = "C", d = "D", f = "F"

    public init(score: Double) {
        switch score {
        case 90...: self = .a
        case 75..<90: self = .b
        case 60..<75: self = .c
        case 40..<60: self = .d
        default: self = .f
        }
    }

    private var rank: Int { LetterGrade.allCases.firstIndex(of: self)! }
    /// A > F.
    public static func < (a: LetterGrade, b: LetterGrade) -> Bool { a.rank > b.rank }
}

/// Turns medians into a 0–100 score. Each part maps linearly from "bad" (0) to "plenty" (100); parts
/// without data are skipped and the rest re-weighted.
public enum WiFiScore {
    struct Part {
        let metric: Metric
        let weight: Double
        let bad: Double
        let plenty: Double
    }

    static let parts: [Part] = [
        Part(metric: .rssi, weight: 0.35, bad: -85, plenty: -55),
        Part(metric: .download, weight: 0.30, bad: 5, plenty: 100),
        Part(metric: .upload, weight: 0.10, bad: 2, plenty: 30),
        Part(metric: .latency, weight: 0.15, bad: 100, plenty: 20),
        Part(metric: .bufferbloat, weight: 0.10, bad: 150, plenty: 20),
    ]

    public static func score(_ samples: [SurveySample]) -> Double? {
        var total = 0.0, weights = 0.0
        for part in parts {
            guard let m = Stats.median(samples.compactMap { part.metric.value(of: $0) }) else { continue }
            var lo = part.bad, hi = part.plenty, x = m
            if part.metric.isLogScale {
                (lo, hi, x) = (log10(lo), log10(hi), log10(max(x, 0.01)))
            }
            let t = max(0, min(1, (x - lo) / (hi - lo)))
            total += part.weight * t * 100
            weights += part.weight
        }
        // Estimated bars stand in for dBm when there's no measured signal at all.
        if samples.allSatisfy({ $0.signal?.rssi == nil }),
           let bars = Stats.median(samples.compactMap { $0.signal?.estimatedBars.map(Double.init) }) {
            total += 0.35 * bars / 4 * 100
            weights += 0.35
        }
        return weights > 0 ? total / weights : nil
    }
}

public struct RoomReport: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var area: Double
    public var sampleCount: Int
    public var medianRSSI: Double?
    public var medianDownload: Double?
    public var medianUpload: Double?
    public var medianLatency: Double?
    public var score: Double?
    public var grade: LetterGrade? { score.map(LetterGrade.init(score:)) }
}

public struct FloorReport: Codable, Hashable, Sendable {
    public var rooms: [RoomReport]
    public var score: Double?
    public var grade: LetterGrade? { score.map(LetterGrade.init(score:)) }
    public var sampleCount: Int
    /// Share of the mapped floor at ≥ -67 dBm, from the RSSI heatmap.
    public var coverage: Double?

    /// Per-room medians and grades. The floor score weights rooms by area, so a big weak living room
    /// counts for more than a closet; with no rooms it's the score over all samples.
    public static func make(plan: FloorPlan, samples: [SurveySample], rssiHeatmap: HeatmapGrid<Double>? = nil,
                            grade: SignalGrade = .standard) -> FloorReport {
        let points = samples.filter { $0.kind == .point }
        let rooms = plan.rooms.map { room -> RoomReport in
            let inside = points.filter { room.polygon.contains($0.planPoint) }
            func med(_ m: Metric) -> Double? { Stats.median(inside.compactMap { m.value(of: $0) }) }
            return RoomReport(id: room.id, name: room.name, area: room.area, sampleCount: inside.count,
                              medianRSSI: med(.rssi), medianDownload: med(.download), medianUpload: med(.upload),
                              medianLatency: med(.latency), score: WiFiScore.score(inside))
        }
        let scored = rooms.filter { $0.score != nil }
        let area = scored.reduce(0) { $0 + $1.area }
        let score: Double? = area > 0
            ? scored.reduce(0) { $0 + $1.score! * $1.area } / area
            : WiFiScore.score(points)
        return FloorReport(rooms: rooms, score: score, sampleCount: points.count,
                           coverage: rssiHeatmap?.fraction(meeting: Double(grade.good)))
    }
}
