import Foundation
import Observation
import WiFiMapperCore

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    private static var store: UserDefaults {
        #if DEBUG
        if ScreenshotMode.isOn { return ScreenshotMode.freshDefaults() }
        #endif
        return .standard
    }

    var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }
    var units: UnitSystem { didSet { defaults.set(units.rawValue, forKey: "units") } }
    /// Whether the Glowfield Signal shortcut has ever sent a reading, so it's worth waiting for the next one.
    var hasLiveSignal: Bool { didSet { defaults.set(hasLiveSignal, forKey: "hasLiveSignal") } }
    var surveyProfile: SpeedTestProfile { didSet { defaults.set(surveyProfile.rawValue, forKey: "surveyProfile") } }
    /// Router address override; empty means "find it automatically".
    var routerAddress: String { didSet { defaults.set(routerAddress, forKey: "routerAddress") } }
    var excellentDBm: Int { didSet { defaults.set(excellentDBm, forKey: "excellentDBm") } }
    var goodDBm: Int { didSet { defaults.set(goodDBm, forKey: "goodDBm") } }
    var fairDBm: Int { didSet { defaults.set(fairDBm, forKey: "fairDBm") } }
    var weakDBm: Int { didSet { defaults.set(weakDBm, forKey: "weakDBm") } }
    /// Seconds between automatic samples in walk mode.
    var walkInterval: Double { didSet { defaults.set(walkInterval, forKey: "walkInterval") } }
    var darkTheme: DarkTheme { didSet { defaults.set(darkTheme.rawValue, forKey: "darkTheme") } }
    var heatmapCellSize: Double { didSet { defaults.set(heatmapCellSize, forKey: "heatmapCellSize") } }

    var grade: SignalGrade {
        SignalGrade(excellent: excellentDBm, good: goodDBm, fair: fairDBm, weak: weakDBm)
    }

    private init() {
        let d = Self.store
        defaults = d
        hasOnboarded = d.bool(forKey: "hasOnboarded")
        units = UnitSystem(rawValue: d.string(forKey: "units") ?? "")
            ?? (Locale.current.measurementSystem == .us ? .imperial : .metric)
        hasLiveSignal = d.bool(forKey: "hasLiveSignal")
        surveyProfile = SpeedTestProfile(rawValue: d.string(forKey: "surveyProfile") ?? "") ?? .quick
        routerAddress = d.string(forKey: "routerAddress") ?? ""
        let g = SignalGrade.standard
        excellentDBm = d.object(forKey: "excellentDBm") as? Int ?? g.excellent
        goodDBm = d.object(forKey: "goodDBm") as? Int ?? g.good
        fairDBm = d.object(forKey: "fairDBm") as? Int ?? g.fair
        weakDBm = d.object(forKey: "weakDBm") as? Int ?? g.weak
        walkInterval = d.object(forKey: "walkInterval") as? Double ?? 2
        darkTheme = DarkTheme(rawValue: d.string(forKey: "darkTheme") ?? "") ?? .standard
        heatmapCellSize = d.object(forKey: "heatmapCellSize") as? Double ?? 0.25
    }

    func resetThresholds() {
        let g = SignalGrade.standard
        excellentDBm = g.excellent
        goodDBm = g.good
        fairDBm = g.fair
        weakDBm = g.weak
    }
}
