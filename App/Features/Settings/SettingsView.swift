import SwiftUI
import WiFiMapperCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            PageList {
                #if os(iOS)
                Section {
                    NavigationLink { LiveSignalView() } label: {
                        LabeledContent("Live Signal", value: settings.hasLiveSignal ? "On" : "Not set up")
                    }
                } header: {
                    Text("Signal strength")
                } footer: {
                    Text("Without it, bars are estimated from latency and speed, and no dBm is shown.")
                }
                #endif

                Section {
                    #if os(macOS)
                    Picker("Dark theme", selection: $settings.darkTheme) {
                        ForEach(DarkTheme.Group.allCases, id: \.self) { group in
                            Section(group.rawValue) {
                                ForEach(DarkTheme.all.filter { $0.group == group }) { Text($0.name).tag($0) }
                            }
                        }
                    }
                    #else
                    NavigationLink { ThemesView() } label: {
                        LabeledContent("Dark theme", value: settings.darkTheme.name)
                    }
                    #endif
                } footer: {
                    Text("Shows when this device is in dark mode.")
                }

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
            .navigationTitle("Settings")
        }
    }
}

#if os(iOS)
/// Every dark theme, with its colors.
struct ThemesView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        PageList {
            ForEach(DarkTheme.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(DarkTheme.all.filter { $0.group == group }) { theme in
                        let isChosen = theme == settings.darkTheme
                        Button { settings.darkTheme = theme } label: {
                            HStack {
                                ThemeLabel(theme: theme)
                                Spacer()
                                if isChosen { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
            }
        }
        .navigationTitle("Dark Theme")
        .inlineTitle()
    }
}

/// A theme's name beside its main colors.
private struct ThemeLabel: View {
    let theme: DarkTheme

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: -6) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                    Circle().fill(color).frame(width: 20, height: 20).overlay { Circle().strokeBorder(.gray.opacity(0.4)) }
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.name)
                Text(theme.note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var colors: [Color] {
        let p = theme.palette
        return [p.page ?? .black, p.accent ?? Color(.accent), p.plan.room, p.find.cool, p.find.mild]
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
                 text: "Apps can't read signal strength on iOS, but a shortcut can. Add the Glowfield Signal shortcut to see real dBm, or start with estimated bars and add it later in Settings.") {
                NavigationLink("Set Up Live Signal") { LiveSignalView() }
                Button("Use Estimates for Now") { settings.hasOnboarded = true }.buttonStyle(.borderless)
                Button("Done") { settings.hasOnboarded = true }
            }
            .tag(2)
        }
        .tabViewStyle(.page)
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .themedPage() // The pages stop short of the screen's edges.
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
                    .prominent()
                    .padding(.bottom, 60)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themedPage()
        }
    }
}
