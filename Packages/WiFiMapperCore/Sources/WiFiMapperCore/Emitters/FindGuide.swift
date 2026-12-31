import Foundation

/// What the Find meter says, and how fast it clicks.
public enum FindGuide {
    public enum Advice: Hashable, Sendable {
        case listening
        /// Not heard for a while: out of range, asleep or switched off.
        case lost
        case veryClose
        case warmer, colder, steady
    }

    /// Radios differ in how often they can be heard. A Mac's Wi-Fi scan takes seconds; Bluetooth devices repeat
    /// themselves several times a second. Following both with one set of numbers would make one of them useless.
    public static func filter(for kind: RadioKind) -> RSSIFilter {
        kind == .wifiAccessPoint ? RSSIFilter(smoothing: 0.6, trendWindow: 20, trendThreshold: 0.25) : RSSIFilter()
    }

    /// Seconds without a reading before it counts as lost.
    public static func patience(for kind: RadioKind) -> TimeInterval { kind == .wifiAccessPoint ? 25 : 10 }

    public static func advice(closeness: Double?, trend: RSSIFilter.Trend, silence: TimeInterval,
                              patience: TimeInterval) -> Advice {
        guard let closeness else { return .listening }
        if silence > patience { return .lost }
        if closeness >= 0.85 { return .veryClose }
        return switch trend {
        case .warmer: .warmer
        case .colder: .colder
        case .steady: .steady
        }
    }

    /// Seconds between clicks: 1.2 when barely heard, 0.08 right beside it. Each step closer speeds the clicks up by the
    /// same proportion, which is how people judge rhythm.
    public static func clickInterval(closeness: Double) -> TimeInterval {
        1.2 * pow(0.08 / 1.2, Swift.min(1, Swift.max(0, closeness)))
    }
}
