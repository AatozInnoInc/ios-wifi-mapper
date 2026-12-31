import SwiftData
import SwiftUI
import WiFiMapperCore

@main
struct WiFiMapperApp: App {
    @State private var settings = AppSettings.shared
    @State private var network = NetworkMonitor()

    var body: some Scene {
        WindowGroup {
            root
                .environment(settings)
                .environment(network)
                .environment(SignalBridge.shared)
                .onOpenURL { url in
                    // glowfield://reading?rssi=-61&noise=-92… from a Shortcut's "Open URL" step.
                    // glowfield://shortcut-done is just the x-callback return trip; the reading
                    // itself arrives through the App Intent.
                    guard url.scheme == "glowfield", url.host() == "reading",
                          let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
                          let reading = ShortcutPayload.parse(query) else { return }
                    SignalBridge.shared.deliver(reading)
                }
                .task { network.start() }
        }
        .modelContainer(for: [ProjectRecord.self, FloorRecord.self, SurveyRecord.self], inMemory: usesSampleData)
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if let route = ScreenshotMode.route { ScreenshotRoot(route: route) } else { RootView() }
        #else
        RootView()
        #endif
    }

    private var usesSampleData: Bool {
        #if DEBUG
        ScreenshotMode.isOn
        #else
        false
        #endif
    }
}

struct RootView: View {
    enum AppTab: Hashable {
        case projects, signal, devices, settings
    }

    @Environment(AppSettings.self) private var settings
    @State var tab = AppTab.projects
    var projectsPath = NavigationPath()

    var body: some View {
        TabView(selection: $tab) {
            ProjectsView(path: projectsPath)
                .tabItem { Label("Projects", systemImage: "house.lodge") }
                .tag(AppTab.projects)
            SignalView()
                .tabItem { Label("Signal", systemImage: "wifi") }
                .tag(AppTab.signal)
            DevicesView()
                .tabItem { Label("Devices", systemImage: "network") }
                .tag(AppTab.devices)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .fullScreenCover(isPresented: Binding(get: { !settings.hasOnboarded }, set: { settings.hasOnboarded = !$0 })) {
            OnboardingView()
        }
    }
}
