import Foundation

/// Turns a jumpy stream of signal readings into what the Find meter shows: a smoothed level, whether the
/// user is getting warmer or colder, and a 0–1 closeness. Bluetooth readings in particular swing by
/// several dB from one advertisement to the next, and a body between phone and device costs 10 dB or more.
public struct RSSIFilter: Sendable {
    public enum Trend: Sendable {
        case warmer, colder, steady
    }

    /// Weight of each new reading in the running average (0–1).
    public var smoothing: Double
    /// A reading this far (dB) from the average is held back. A second one in the same direction is a real
    /// change, such as stepping round a corner, and is accepted.
    public var outlierThreshold: Double
    /// How much recent history the trend looks at, in seconds.
    public var trendWindow: TimeInterval
    /// How fast (dB per second) the level must change to count as warmer or colder.
    public var trendThreshold: Double

    /// The smoothed level in dBm, once there's a reading.
    public private(set) var value: Double?
    private var pendingOutlier: Double?
    private var recent: [(time: Date, value: Double)] = []

    public init(smoothing: Double = 0.3, outlierThreshold: Double = 15, trendWindow: TimeInterval = 4,
                trendThreshold: Double = 0.5) {
        self.smoothing = smoothing
        self.outlierThreshold = outlierThreshold
        self.trendWindow = trendWindow
        self.trendThreshold = trendThreshold
    }

    /// Adds a reading (dBm) and returns the smoothed level.
    @discardableResult
    public mutating func add(_ rssi: Double, at time: Date) -> Double {
        guard let current = value else {
            value = rssi
            remember(time)
            return rssi
        }
        let deviation = rssi - current
        if abs(deviation) > outlierThreshold {
            if let held = pendingOutlier, (held - current).sign == deviation.sign {
                pendingOutlier = nil
                value = (held + rssi) / 2
            } else {
                pendingOutlier = rssi
                return current
            }
        } else {
            pendingOutlier = nil
            value = current + smoothing * deviation
        }
        remember(time)
        return value!
    }

    public mutating func reset() {
        value = nil
        pendingOutlier = nil
        recent = []
    }

    private mutating func remember(_ time: Date) {
        let window = trendWindow
        recent.append((time, value!))
        recent.removeAll { time.timeIntervalSince($0.time) > window }
    }

    /// The least-squares slope of the smoothed level over the trend window. Steady until there are at least
    /// three readings spanning a second or more.
    public var trend: Trend {
        guard recent.count >= 3, let first = recent.first, let last = recent.last,
              last.time.timeIntervalSince(first.time) >= 1 else { return .steady }
        let ts = recent.map { $0.time.timeIntervalSince(first.time) }
        let vs = recent.map(\.value)
        let n = Double(recent.count)
        let meanT = ts.reduce(0, +) / n, meanV = vs.reduce(0, +) / n
        var num = 0.0, den = 0.0
        for (t, v) in zip(ts, vs) {
            num += (t - meanT) * (v - meanV)
            den += (t - meanT) * (t - meanT)
        }
        guard den > 0 else { return .steady }
        let slope = num / den
        if slope > trendThreshold { return .warmer }
        if slope < -trendThreshold { return .colder }
        return .steady
    }

    /// Nil before the first reading.
    public var closeness: Double? { value.map(Self.closeness) }

    /// 0 at −95 dBm (barely heard) to 1 at −35 dBm (next to it).
    public static func closeness(of level: Double) -> Double { Swift.min(1, Swift.max(0, (level + 95) / 60)) }
}
