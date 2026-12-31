import Foundation

/// Where a followed emitter probably is.
public struct FindEstimate: Hashable, Sendable {
    public var position: PlanPoint
    /// Metres from `position` within which another spot explains the readings almost as well (RMS error
    /// within 1 dB of the best), and never less than `FindSession.bestCase`. Shown as a ring around the pin.
    public var uncertainty: Double
    public var fit: PathLossFit
}

/// One hunt for one emitter. Readings drive the meter; readings with a position (an AR pose, or a tap on the
/// plan) also feed a location estimate from the same path-loss search that finds routers (`APLocator`).
public struct FindSession: Sendable {
    public var target: FindTarget
    /// The candidate being followed. Readings for other emitters are ignored.
    public var emitterID: String?
    public private(set) var filter: RSSIFilter
    /// Positioned readings are averaged per square of this size (metres). Averaging smooths noise, and keeps a
    /// long walk cheap to solve.
    public let cellSize: Double

    private struct CellKey: Hashable, Sendable {
        var x: Int
        var y: Int
    }

    private struct Cell: Sendable {
        var sumX = 0.0, sumY = 0.0, sumRSSI = 0.0
        var count = 0
    }

    private var cells: [CellKey: Cell] = [:]

    /// Indoors, reflections off walls, metal and people shift a signal by several dB, so however well the readings
    /// happen to fit, nothing closer than this (metres) can be promised.
    public static let bestCase = 1.5

    /// Bluetooth radios report 127 when they have no reading, which would otherwise look like a perfect signal.
    private static let noReading = 127
    static func isUsable(_ rssi: Int) -> Bool { rssi < noReading }

    public init(target: FindTarget, emitterID: String? = nil, filter: RSSIFilter = RSSIFilter(),
                cellSize: Double = 0.5) {
        self.target = target
        self.emitterID = emitterID
        self.filter = filter
        self.cellSize = cellSize
    }

    /// Adds a reading of the followed emitter. Returns the smoothed level, or nil when the reading was
    /// ignored (another emitter, or no signal strength).
    @discardableResult
    public mutating func record(_ observation: EmitterObservation) -> Double? {
        guard let emitterID, observation.emitterID == emitterID,
              let rssi = observation.rssi, Self.isUsable(rssi) else { return nil }
        let level = filter.add(Double(rssi), at: observation.timestamp)
        if let p = observation.position?.planPoint {
            let key = CellKey(x: Int((p.x / cellSize).rounded(.down)), y: Int((p.y / cellSize).rounded(.down)))
            var cell = cells[key] ?? Cell()
            cell.sumX += p.x
            cell.sumY += p.y
            cell.sumRSSI += Double(rssi)
            cell.count += 1
            cells[key] = cell
        }
        return level
    }

    /// Starts over, e.g. after switching to another candidate.
    public mutating func reset(following emitterID: String? = nil) {
        self.emitterID = emitterID
        filter.reset()
        cells = [:]
    }

    /// Forgets where readings were taken but keeps the meter going, for switching between AR and a plan, whose
    /// coordinates have nothing to do with each other.
    public mutating func forgetPositions() { cells = [:] }

    /// The averaged readings the estimate works from, one per visited square.
    public var samples: [(point: PlanPoint, rssi: Double)] {
        cells.sorted { ($0.key.y, $0.key.x) < ($1.key.y, $1.key.x) }.map { _, c in
            let n = Double(c.count)
            return (PlanPoint(c.sumX / n, c.sumY / n), c.sumRSSI / n)
        }
    }

    /// Nil until the walk covers enough ground. The locator needs four or more squares whose levels span
    /// at least 6 dB.
    public func estimate(plan: FloorPlan = FloorPlan()) -> FindEstimate? {
        let s = samples
        guard let best = APLocator.locate(samples: s, plan: plan) else { return nil }
        let reach = 6.0, step = 0.5
        var radius = Self.bestCase
        for dy in stride(from: -reach, through: reach, by: step) {
            for dx in stride(from: -reach, through: reach, by: step) {
                let d = (dx * dx + dy * dy).squareRoot()
                guard d > radius, d <= reach else { continue }
                let p = best.position + PlanPoint(dx, dy)
                if !plan.isEmpty, !plan.isOnFloor(p) { continue }
                if let f = PathLossFitter.fit(ap: p, samples: s, plan: plan), f.rmsError <= best.fit.rmsError + 1 {
                    radius = d
                }
            }
        }
        return FindEstimate(position: best.position, uncertainty: radius, fit: best.fit)
    }
}
