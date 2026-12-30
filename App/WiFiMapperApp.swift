import SwiftData
import SwiftUI
import WiFiMapperCore

@main
struct WiFiMapperApp: App {
    @State private var settings = AppSettings.shared
    @State private var network = NetworkMonitor()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(network)
                .environment(SignalBridge.shared)
                .onOpenURL { url in
                    // wifimapper://reading?rssi=-61&noise=-92… from a Shortcut's "Open URL" step.
                    // wifimapper://shortcut-done is just the x-callback return trip; the reading
                    // itself arrives through the App Intent.
                    guard url.scheme == "wifimapper", url.host() == "reading",
                          let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
                          let reading = ShortcutPayload.parse(query) else { return }
                    SignalBridge.shared.deliver(reading)
                }
                .task { network.start() }
        }
        .modelContainer(for: [ProjectRecord.self, FloorRecord.self, SurveyRecord.self])
    }
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        TabView {
            ProjectsView()
                .tabItem { Label("Projects", systemImage: "house.lodge") }
            SignalView()
                .tabItem { Label("Signal", systemImage: "wifi") }
            DevicesView()
                .tabItem { Label("Devices", systemImage: "network") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .fullScreenCover(isPresented: Binding(get: { !settings.hasOnboarded }, set: { settings.hasOnboarded = !$0 })) {
            OnboardingView()
        }
    }
}
