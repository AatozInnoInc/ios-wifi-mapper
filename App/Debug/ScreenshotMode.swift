#if DEBUG
import SwiftData
import SwiftUI
import WiFiMapperCore

/// Screenshot runs launch a Debug build with SCREENSHOT_ROUTE naming one screen. The app then opens that screen
/// on sample data, held in memory, and touches neither the network nor saved projects, so a picture never shows a
/// real network, device or home. Release builds, which is what TestFlight gets, contain none of this.
enum ScreenshotMode {
    /// "signal-dark" is the signal screen in dark mode, and "signal-spaceCow" in that theme.
    private static let request = ProcessInfo.processInfo.environment["SCREENSHOT_ROUTE"]?.split(separator: "-", maxSplits: 1).map(String.init)
    static let route = request?.first
    private static let look = request?.count == 2 ? request?.last : nil
    static let isDark = look != nil
    static var isOn: Bool { route != nil }
    /// A stopped clock, so dates don't change the pictures from one day to the next.
    static let now = Date(timeIntervalSince1970: 1_781_535_600) // 2026-06-15 15:00 UTC

    /// Preferences that start empty on every launch and leave the user's own alone.
    static func freshDefaults() -> UserDefaults {
        let name = "screenshots"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(true, forKey: "hasOnboarded")
        d.set(UnitSystem.metric.rawValue, forKey: "units")
        d.set(true, forKey: "hasLiveSignal")
        d.set(look, forKey: "darkTheme")
        return d
    }
}

/// Opens the screen named by SCREENSHOT_ROUTE.
struct ScreenshotRoot: View {
    let route: String
    @Environment(\.modelContext) private var context
    @State private var project: ProjectRecord?

    var body: some View {
        Group {
            if let project, let floor = project.sortedFloors.first {
                screen(project, floor)
            } else {
                Color.clear
            }
        }
        .task {
            for r in SampleData.signalHistory { SignalBridge.shared.deliver(r) }
            project = ProjectRecord.importArchive(SampleData.project, into: context)
        }
        .task { await FullPageCapture.serve() }
        .preferredColorScheme(ScreenshotMode.isDark ? .dark : nil)
        // Or a picture could be taken halfway through a change.
        .transaction { $0.disablesAnimations = true }
    }

    @ViewBuilder
    private func screen(_ project: ProjectRecord, _ floor: FloorRecord) -> some View {
        switch route {
        case "projects": RootView()
        case "project": RootView(projectsPath: NavigationPath([project]))
        case "floor": RootView(projectsPath: path(project, floor))
        case "signal": RootView(tab: .signal)
        case "devices": RootView(tab: .devices)
        case "bluetooth": RootView(tab: .devices, devices: .bluetooth)
        case "wifi": RootView(tab: .devices, devices: .wifi)
        case "find": NavigationStack { FindView(SampleData.sightings[0].emitter, on: floor) }
        case "target":
            NavigationStack {
                FindTargetView(bluetooth: .bluetooth(), wifi: .wifi(), hosts: SampleData.hosts, query: "02:00:00:12:34:58")
            }
        #if os(macOS)
        case "settings": SettingsView()
        case "survey":
            if let survey = floor.sortedSurveys.last { ManualSurveyView(floor: floor, survey: survey, image: nil) }
        #else
        case "settings": RootView(tab: .settings)
        case "shortcut": NavigationStack { LiveSignalView() }
        case "themes": NavigationStack { ThemesView() }
        case "scan": ScanControlsPicture()
        case "arFind": ARFindPicture()
        case "arSurvey":
            if let survey = floor.sortedSurveys.last {
                SurveyView(session: SurveySession(floor: floor, survey: survey, context: context, ghost: [2.85, 1.7]))
            }
        #endif
        case "insights": NavigationStack { InsightsView(floor: floor, survey: floor.sortedSurveys.last) }
        case "compare": NavigationStack { CompareView(floor: floor) }
        case "export": NavigationStack { ExportView(project: project) }
        case "welcome": OnboardingView()
        default: Text("No screenshot route named “\(route)”.")
        }
    }

    private func path(_ project: ProjectRecord, _ floor: FloorRecord) -> NavigationPath {
        var p = NavigationPath([project])
        p.append(floor)
        return p
    }
}

#if os(iOS)
/// Following a device through the camera, in `PictureRoom`.
private struct ARFindPicture: View {
    var body: some View { FollowInAR(SampleData.sightings[0].emitter) }
}

/// The scan screen's buttons on a plain wall, because a simulator has no camera: while testing, then while scanning.
private struct ScanControlsPicture: View {
    @State private var metric = Metric.rssi
    @State private var heat = true
    @State private var walk = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            controls(scanning: false)
            controls(scanning: true)
        }
        .padding()
        .background(Color(red: 0.55, green: 0.5, blue: 0.45).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    private func controls(scanning: Bool) -> some View {
        SurveyControls(isScanning: scanning, canScan: true, isMeasuring: false, canTest: true, canMark: true, metric: $metric,
                       showHeatFloor: $heat, walkMode: $walk, scanRoom: {}, finishRoom: {}, test: {}, mark: {})
    }
}
#endif
#endif
