import Foundation
import Observation
import WiFiMapperCore

/// How the app gets signal strength for a measurement.
enum SignalSourcePreference: String, CaseIterable, Identifiable {
    /// Open the companion Shortcut for each test point, then come back.
    case shortcut
    /// Wait for the Shortcut to be run by Back Tap or the Action Button (the app stays open).
    case handsFree
    /// No Shortcut: estimate bars from latency and speed.
    case estimate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shortcut: "Run Shortcut automatically"
        case .handsFree: "Back Tap / Action Button"
        case .estimate: "Estimate (no dBm)"
        }
    }
}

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
    var signalSource: SignalSourcePreference { didSet { defaults.set(signalSource.rawValue, forKey: "signalSource") } }
    /// Name of the companion Shortcut in the Shortcuts app.
    var shortcutName: String { didSet { defaults.set(shortcutName, forKey: "shortcutName") } }
    var surveyProfile: SpeedTestProfile { didSet { defaults.set(surveyProfile.rawValue, forKey: "surveyProfile") } }
    /// Router address override; empty means "find it automatically".
    var routerAddress: String { didSet { defaults.set(routerAddress, forKey: "routerAddress") } }
    var excellentDBm: Int { didSet { defaults.set(excellentDBm, forKey: "excellentDBm") } }
    var goodDBm: Int { didSet { defaults.set(goodDBm, forKey: "goodDBm") } }
    var fairDBm: Int { didSet { defaults.set(fairDBm, forKey: "fairDBm") } }
    var weakDBm: Int { didSet { defaults.set(weakDBm, forKey: "weakDBm") } }
    /// Seconds between automatic samples in walk mode.
    var walkInterval: Double { didSet { defaults.set(walkInterval, forKey: "walkInterval") } }
    var heatmapCellSize: Double { didSet { defaults.set(heatmapCellSize, forKey: "heatmapCellSize") } }

    /// Whether dBm is available: always on a Mac, only through the Shortcut on iPhone and iPad.
    var readsSignal: Bool {
        #if os(macOS)
        true
        #else
        signalSource != .estimate
        #endif
    }

    var grade: SignalGrade {
        SignalGrade(excellent: excellentDBm, good: goodDBm, fair: fairDBm, weak: weakDBm)
    }

    private init() {
        let d = Self.store
        defaults = d
        hasOnboarded = d.bool(forKey: "hasOnboarded")
        units = UnitSystem(rawValue: d.string(forKey: "units") ?? "")
            ?? (Locale.current.measurementSystem == .us ? .imperial : .metric)
        signalSource = SignalSourcePreference(rawValue: d.string(forKey: "signalSource") ?? "") ?? .estimate
        shortcutName = d.string(forKey: "shortcutName") ?? "Glowfield Reading"
        surveyProfile = SpeedTestProfile(rawValue: d.string(forKey: "surveyProfile") ?? "") ?? .quick
        routerAddress = d.string(forKey: "routerAddress") ?? ""
        let g = SignalGrade.standard
        excellentDBm = d.object(forKey: "excellentDBm") as? Int ?? g.excellent
        goodDBm = d.object(forKey: "goodDBm") as? Int ?? g.good
        fairDBm = d.object(forKey: "fairDBm") as? Int ?? g.fair
        weakDBm = d.object(forKey: "weakDBm") as? Int ?? g.weak
        walkInterval = d.object(forKey: "walkInterval") as? Double ?? 2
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
