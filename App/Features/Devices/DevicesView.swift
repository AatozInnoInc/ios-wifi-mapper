import SwiftUI
import WiFiMapperCore

/// Everything around: devices on the network, Bluetooth, and Wi-Fi access points.
struct DevicesView: View {
    enum Source: String, CaseIterable, Identifiable {
        case network = "Network", bluetooth = "Bluetooth", wifi = "Wi-Fi"
        var id: String { rawValue }
    }

    @State var source = Source.network
    @State private var scanner = DeviceScanner()
    @State private var bluetooth = RadioModel.bluetooth()
    @State private var wifi = RadioModel.wifi()
    #if os(iOS)
    @Environment(AppSettings.self) private var settings
    @State private var location = LocationPermission()
    /// Being followed through the camera.
    @State private var inAR: Emitter?
    @State private var hasNoRouter = false
    #endif

    var body: some View {
        NavigationStack {
            PageList {
                Section {
                    Picker("Show", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    NavigationLink {
                        FindTargetView(bluetooth: bluetooth, wifi: wifi, hosts: scanner.hosts)
                    } label: {
                        Label("Find a Device", systemImage: "scope")
                    }
                    #if os(iOS)
                    if Platform.hasAR { routerInAR }
                    #endif
                }
                switch source {
                case .network: NetworkDevices(scanner: scanner)
                case .bluetooth: NearbyRadios(model: bluetooth, note: Self.bluetoothNote, openAR: openAR)
                case .wifi: NearbyRadios(model: wifi, note: Self.wifiNote, openAR: openAR)
                }
            }
            .navigationTitle("Devices")
            // Each source listens only while it's the one on screen.
            .task(id: source) {
                switch source {
                case .network: await scanner.watch()
                case .bluetooth: await bluetooth.listen()
                case .wifi: await wifi.listen()
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $inAR) { FollowInAR($0) }
            #endif
        }
    }

    /// Nil where there's no AR.
    private var openAR: ((Emitter) -> Void)? {
        #if os(iOS)
        Platform.hasAR ? { inAR = $0 } : nil
        #else
        nil
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private var routerInAR: some View {
        if settings.hasLiveSignal {
            Button {
                Task { await findRouter() }
            } label: {
                routerLabel("Leads you to the access point you're connected to.")
            }
            if hasNoRouter { Text(AccessPointScanner.notJoined).font(.callout).foregroundStyle(.orange) }
        } else {
            NavigationLink { LiveSignalView() } label: { routerLabel("Set up live signal first.") }
        }
    }

    private func routerLabel(_ note: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text("Find Your Router in AR")
                // Not .secondary, which in a button is a fainter version of its color.
                Text(note).font(.caption).foregroundStyle(Color.secondary)
            }
        } icon: {
            Image(systemName: "arkit")
        }
    }

    private func findRouter() async {
        if !location.isGranted { location.request() }
        let router = await AccessPointScanner.joined()
        hasNoRouter = router == nil
        inAR = router
    }
    #endif

    #if os(macOS)
    static let bluetoothNote = "Bluetooth LE devices, loudest first. Apple hides their addresses from apps. Classic Bluetooth devices show theirs, but only answer in pairing mode or when connected to this Mac."
    static let wifiNote = "Every access point this Mac can hear, loudest first. The level updates every few seconds."
    #else
    static let bluetoothNote = "Bluetooth LE devices, loudest first. Apple hides their addresses from apps, and older Bluetooth devices, such as many speakers, can't be seen from iPhone and iPad."
    static let wifiNote = "iPhone and iPad only let apps see the access point you're connected to. With live signal set up, you can follow it to where it is. A Mac can see every one nearby."
    #endif
}

private struct NearbyRadios: View {
    let model: RadioModel
    let note: String
    let openAR: ((Emitter) -> Void)?
    @State private var location = LocationPermission()

    var body: some View {
        Section {
            ForEach(model.problems, id: \.self) { Text($0).font(.callout).foregroundStyle(.orange) }
            if !location.isGranted, model.problems.contains(where: { $0.contains("location") }) {
                Button("Allow Location Access") { location.request() }
            }
            if model.heard.isEmpty {
                if model.problems.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Listening…").foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(model.heard) { h in
                    if Finder.canFollow(h.emitter.kind) {
                        NavigationLink { FindView(h.emitter) } label: { HeardRow(heard: h, openAR: openAR) }
                    } else {
                        HeardRow(heard: h)
                    }
                }
            }
        } header: {
            Text(model.heard.isEmpty ? "Nearby" : "\(model.heard.count) nearby")
        } footer: {
            Text(note)
        }
    }
}

private struct HeardRow: View {
    @Environment(AppSettings.self) private var settings
    let heard: HeardEmitter
    var openAR: ((Emitter) -> Void)?

    var body: some View {
        HStack {
            Image(systemName: icon).frame(width: 24).foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(heard.emitter.name ?? "Unnamed").font(.subheadline)
                    .foregroundStyle(heard.emitter.name == nil ? .secondary : .primary)
                if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let level = heard.level {
                Text("\(Int(level.rounded())) dBm").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                SignalBarsView(bars: settings.grade.level(forRSSI: Int(level.rounded())).rawValue, size: 16)
            }
            if let openAR {
                Button("Find in AR", systemImage: "arkit") { openAR(heard.emitter) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title3)
                    .padding(.leading, 6)
            }
        }
    }

    private var details: String {
        [heard.emitter.maker(), heard.emitter.address?.description, heard.channel.map { "Channel \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var icon: String {
        switch heard.emitter.kind {
        case .wifiAccessPoint: "wifi"
        case .bluetoothClassic: "hifispeaker"
        default: "dot.radiowaves.left.and.right"
        }
    }
}

private struct NetworkDevices: View {
    private static let noSignal = Platform.hasAR
        ? " Apps only learn a network device's address, not its signal, so AR can't lead you to one. Your router is the exception."
        : ""
    @Environment(NetworkMonitor.self) private var network
    @Environment(AppSettings.self) private var settings
    let scanner: DeviceScanner

    var body: some View {
        Section {
            Button {
                Task { await scanner.scan() }
            } label: {
                Label(scanner.scanning ? "Scanning…" : "Scan Network", systemImage: "dot.radiowaves.left.and.right")
            }
            .disabled(scanner.scanning || !network.isWiFi)
            if scanner.scanning { ProgressView(value: scanner.progress) }
        } footer: {
            Text("Lists devices that announce themselves (Bonjour) or answer on common ports. Many phones and smart devices stay silent, so the real count is usually higher." + Self.noSignal)
        }

        if !scanner.changes.isEmpty {
            Section("Just changed") {
                ForEach(scanner.changes.prefix(5)) { c in
                    HStack {
                        Image(systemName: c.isBack ? "arrow.up.circle.fill" : "bolt.slash.circle.fill")
                            .frame(width: 24)
                            .foregroundStyle(c.isBack ? .green : .orange)
                        Text("\(c.name) \(c.isBack ? "is back" : "went offline")").font(.subheadline)
                        Spacer()
                        Text(c.time.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .sensoryFeedback(.warning, trigger: scanner.changes.first?.id)
        }

        if !scanner.hosts.isEmpty {
            Section {
                ForEach(scanner.hosts) { row($0) }
            } header: {
                Text("\(scanner.hosts.count) responding devices")
            } footer: {
                Text("To find out which is which, leave this open and unplug things one at a time. A device is marked offline after about 15 seconds without an answer. Check one off once you've found it.")
            }
        }

        if !scanner.services.isEmpty {
            Section("Services") {
                ForEach(scanner.services) { s in
                    VStack(alignment: .leading) {
                        Text(s.name).font(.subheadline)
                        Text(s.kind).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func row(_ h: DeviceScanner.Host) -> some View {
        let isOffline = scanner.offline.contains(h.ip), isLocated = scanner.isLocated(h)
        return HStack {
            Image(systemName: icon(for: h)).frame(width: 24).foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(h.hostname ?? h.ip).font(.subheadline)
                Text(details(h)).font(.caption).foregroundStyle(.secondary)
            }
            .opacity(isOffline ? 0.5 : 1)
            Spacer()
            Text(isOffline ? "Offline" : String(format: "%.0f ms", h.rttMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isOffline ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            Button {
                scanner.setLocated(h, !isLocated)
            } label: {
                Image(systemName: isLocated ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(isLocated ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .accessibilityLabel(isLocated ? "Located" : "Mark as located")
        }
    }

    private func details(_ h: DeviceScanner.Host) -> String {
        [h.hostname == nil ? nil : h.ip, h.maker, h.address?.description, portName(h.port)].compactMap { $0 }.joined(separator: " · ")
    }

    private func icon(for h: DeviceScanner.Host) -> String {
        if h.ip == NetworkInfo.routerAddress(settings: settings) { return "wifi.router" }
        switch h.port {
        case 62078: return "iphone"
        case 8008: return "tv"
        case 9100: return "printer"
        case 1400: return "hifispeaker"
        case 445: return "externaldrive.connected.to.line.below"
        default: return "desktopcomputer"
        }
    }

    private func portName(_ p: UInt16) -> String {
        switch p {
        case 80: "Web"
        case 443: "HTTPS"
        case 62078: "Apple device"
        case 8008: "Chromecast"
        case 445: "File sharing"
        case 9100: "Printer"
        case 1400: "Sonos"
        default: "Port \(p)"
        }
    }
}
