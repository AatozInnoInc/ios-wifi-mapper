import SwiftUI
import WiFiMapperCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                #if os(iOS)
                Section {
                    Picker("Signal source", selection: $settings.signalSource) {
                        ForEach(SignalSourcePreference.allCases) { Text($0.title).tag($0) }
                    }
                    NavigationLink("Set Up the Shortcut") { ShortcutSetupView() }
                    TextField("Shortcut name", text: $settings.shortcutName)
                        .autocorrectionDisabled()
                } header: {
                    Text("Signal strength")
                } footer: {
                    Text(sourceFooter)
                }
                #endif

                Section("Survey") {
                    Picker("Test at each point", selection: $settings.surveyProfile) {
                        Text("Quick (~6 s)").tag(SpeedTestProfile.quick)
                        Text("Full (~20 s)").tag(SpeedTestProfile.full)
                    }
                    #if os(iOS)
                    Stepper("Walk mode: every \(Int(settings.walkInterval)) s", value: $settings.walkInterval, in: 1...10)
                    #endif
                    Picker("Heatmap detail", selection: $settings.heatmapCellSize) {
                        Text("Fine (25 cm)").tag(0.25)
                        Text("Normal (50 cm)").tag(0.5)
                        Text("Coarse (1 m)").tag(1.0)
                    }
                    Picker("Units", selection: $settings.units) {
                        Text("Metric").tag(UnitSystem.metric)
                        Text("Imperial").tag(UnitSystem.imperial)
                    }
                }

                Section {
                    TextField("Router address (automatic)", text: $settings.routerAddress)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                } header: {
                    Text("Router")
                } footer: {
                    Text("Leave blank to find it automatically. Set it to test a different one, e.g. 192.168.0.254.")
                }

                Section {
                    Stepper("Excellent: \(settings.excellentDBm) dBm and up", value: $settings.excellentDBm, in: -70 ... -40)
                    Stepper("Good: \(settings.goodDBm) dBm and up", value: $settings.goodDBm, in: -80 ... -50)
                    Stepper("Fair: \(settings.fairDBm) dBm and up", value: $settings.fairDBm, in: -85 ... -60)
                    Stepper("Weak: \(settings.weakDBm) dBm and up", value: $settings.weakDBm, in: -95 ... -70)
                    Button("Reset to Defaults") { settings.resetThresholds() }
                } header: {
                    Text("Signal thresholds")
                } footer: {
                    Text("These set the bars, colours and coverage numbers. -67 dBm is the usual minimum for video calls.")
                }

                Section {
                    Button("Show Welcome Again") { settings.hasOnboarded = false }
                } footer: {
                    Text("Glowfield keeps scans and measurements on this device. Speed tests talk to Cloudflare's speed-test servers, which see your IP address as with any website.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
        }
    }

    #if os(iOS)
    private var sourceFooter: String {
        switch settings.signalSource {
        case .shortcut:
            "At each test point the app briefly opens Shortcuts to read the signal, then comes back."
        case .handsFree:
            "Run the Shortcut with Back Tap or the Action Button during a test. The app stays on screen, so AR tracking isn't interrupted."
        case .estimate:
            "Without the Shortcut, bars are estimated from latency and speed and no dBm is shown. iOS doesn't let apps read signal strength directly."
        }
    }
    #endif
}

#if os(iOS)
struct ShortcutSetupView: View {
    @Environment(AppSettings.self) private var settings
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        List {
            Section {
                Text("iOS doesn't give apps the Wi-Fi signal strength. Apple's Shortcuts app can read it with its **Get Network Details** action, so Glowfield uses a small Shortcut to pass it along.")
            }

            if let url = ShortcutRunner.installURL {
                Section {
                    Link(destination: url) { Label("Add the Glowfield Shortcut", systemImage: "plus.app") }
                } footer: {
                    Text("Then come back here and tap Test.")
                }
            }

            Section("Build it yourself") {
                step(1, "Open Shortcuts and create a new Shortcut named “\(settings.shortcutName)”.")
                step(2, "Add **Get Network Details**. Set it to Wi-Fi and RSSI.")
                step(3, "Add more Get Network Details actions for Noise, Channel Number, TX Rate, RX Rate, Wi-Fi Standard, BSSID and Network Name.")
                step(4, "Add **Log Wi-Fi Reading** (from Glowfield) and fill each field with the matching result.")
                step(5, "Optional, for hands-free use: Settings › Accessibility › Touch › Back Tap › Double Tap › choose the Shortcut. Or assign it to the Action Button.")
            }

            Section {
                Button {
                    Task { await test() }
                } label: {
                    Label(testing ? "Waiting for the Shortcut…" : "Test", systemImage: "checkmark.circle")
                }
                .disabled(testing)
                if let result { Text(result).font(.callout) }
            }
        }
        .navigationTitle("Signal Shortcut")
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).frame(width: 24, height: 24).background(Circle().fill(.tint.opacity(0.2)))
            Text(text)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        if let r = await ShortcutRunner.measure(name: settings.shortcutName) {
            result = "Received \(r.strengthText)" + (r.channel.map { " on channel \($0)" } ?? "") + ". You're set."
            if settings.signalSource == .estimate { settings.signalSource = .shortcut }
        } else {
            result = "No reading arrived. Check the Shortcut's name matches exactly and that it ends with Log Wi-Fi Reading."
        }
    }
}

#endif

struct OnboardingView: View {
    @Environment(AppSettings.self) private var settings
    @State private var location = LocationPermission()
    @State private var page = 0

    #if os(macOS)
    var body: some View {
        if page == 0 {
            card(icon: "house.lodge", title: "Map your Wi-Fi",
                 text: "Open a floor plan image, or a project you scanned on your iPhone or iPad. Then carry your Mac around, click where you are, and Glowfield measures the Wi-Fi there.") {
                Button("Next") { page = 1 }.keyboardShortcut(.defaultAction)
            }
        } else {
            card(icon: "location", title: "Network name access",
                 text: "macOS only shares your Wi-Fi network's name and access point with apps that have location access. Glowfield doesn't record your location. Signal strength works without it.") {
                if location.isGranted {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Done") { settings.hasOnboarded = true }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Allow Location Access") { location.request() }
                    Button("Not Now") { settings.hasOnboarded = true }.buttonStyle(.borderless)
                }
            }
        }
    }
    #else
    var body: some View {
        TabView(selection: $page) {
            card(icon: "house.lodge", title: "Map your Wi-Fi",
                 text: "Walk through your home with the camera. Glowfield builds a floor plan as you go and tests Wi-Fi wherever you tap.") {
                Button("Next") { withAnimation { page = 1 } }
            }
            .tag(0)

            card(icon: "location", title: "Network name access",
                 text: "iOS only shares your Wi-Fi network's name and access point with apps that have location access. Glowfield doesn't record your location.") {
                if location.isGranted {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Next") { withAnimation { page = 2 } }
                } else {
                    Button("Allow Location Access") { location.request() }
                    Button("Not Now") { withAnimation { page = 2 } }.buttonStyle(.borderless)
                }
            }
            .tag(1)

            card(icon: "antenna.radiowaves.left.and.right", title: "Signal strength in dBm",
                 text: "Apps can't read signal strength on iOS, but Shortcuts can. Set up the Glowfield Shortcut to record real dBm, or start with estimated bars and set it up later in Settings.") {
                NavigationLink("Set Up the Shortcut") { ShortcutSetupView() }
                Button("Use Estimates for Now") { settings.hasOnboarded = true }.buttonStyle(.borderless)
                Button("Done") { settings.hasOnboarded = true }
            }
            .tag(2)
        }
        .tabViewStyle(.page)
        .indexViewStyle(.page(backgroundDisplayMode: .always))
    }
    #endif

    private func card<Actions: View>(icon: String, title: String, text: String, @ViewBuilder actions: () -> Actions) -> some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: icon).font(.system(size: 64)).foregroundStyle(.tint)
                Text(title).font(.title.bold())
                Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, 32)
                Spacer()
                VStack(spacing: 12) { actions() }
                    .buttonStyle(.borderedProminent)
                    .padding(.bottom, 60)
            }
        }
    }
}
