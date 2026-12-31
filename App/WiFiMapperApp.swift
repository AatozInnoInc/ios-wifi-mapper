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
                #if os(iOS)
                .onOpenURL { url in
                    // glowfield://reading?rssi=-61&noise=-92… from a Shortcut's "Open URL" step.
                    // glowfield://shortcut-done is just the x-callback return trip; the reading
                    // itself arrives through the App Intent.
                    guard url.scheme == "glowfield", url.host() == "reading",
                          let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
                          let reading = ShortcutPayload.parse(query) else { return }
                    SignalBridge.shared.deliver(reading)
                }
                #endif
                .task { network.start() }
        }
        .modelContainer(for: [ProjectRecord.self, FloorRecord.self, SurveyRecord.self], inMemory: usesSampleData)
        #if os(macOS)
        .defaultSize(width: 1080, height: 760)
        #endif

        #if os(macOS)
        // Glowfield › Settings…, where Mac apps keep them.
        Settings {
            SettingsView().environment(settings).frame(width: 540, height: 680)
        }
        #endif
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
    enum AppTab: Hashable, CaseIterable {
        case projects, signal, devices
        #if os(iOS)
        case settings
        #endif

        var label: some View {
            switch self {
            #if os(macOS)
            case .projects: Label("Projects", systemImage: "house") // The lodge is too wide for a sidebar.
            #else
            case .projects: Label("Projects", systemImage: "house.lodge")
            #endif
            case .signal: Label("Signal", systemImage: "wifi")
            case .devices: Label("Devices", systemImage: "network")
            #if os(iOS)
            case .settings: Label("Settings", systemImage: "gearshape")
            #endif
            }
        }
    }

    @Environment(AppSettings.self) private var settings
    @State var tab = AppTab.projects
    var projectsPath = NavigationPath()
    var devices = DevicesView.Source.network

    var body: some View {
        #if os(macOS)
        NavigationSplitView {
            List(AppTab.allCases, id: \.self, selection: Binding(get: { tab }, set: { tab = $0 ?? tab })) { $0.label }
                .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            page(tab)
        }
        .frame(minWidth: 820, minHeight: 560)
        .sheet(isPresented: welcome) { OnboardingView().frame(width: 520, height: 460) }
        #else
        TabView(selection: $tab) {
            ForEach(AppTab.allCases, id: \.self) { t in
                page(t).tabItem { t.label }.tag(t)
            }
        }
        .fullScreenCover(isPresented: welcome) { OnboardingView() }
        #endif
    }

    private var welcome: Binding<Bool> { Binding(get: { !settings.hasOnboarded }, set: { settings.hasOnboarded = !$0 }) }

    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .projects: ProjectsView(path: projectsPath)
        case .signal: SignalView()
        case .devices: DevicesView(source: devices)
        #if os(iOS)
        case .settings: SettingsView()
        #endif
        }
    }
}
