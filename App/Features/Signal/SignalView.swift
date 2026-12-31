import Charts
import Observation
import SwiftUI
import WiFiMapperCore

/// Speed-test history, kept in a JSON file.
@MainActor
@Observable
final class SpeedHistoryStore {
    static let shared = SpeedHistoryStore()
    private(set) var results: [SpeedTestResult] = []
    private let url = URL.documentsDirectory.appending(path: "speed-history.json")

    private init() {
        #if DEBUG
        if ScreenshotMode.isOn {
            results = SampleData.speedHistory
            return
        }
        #endif
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        results = (try? d.decode([SpeedTestResult].self, from: Data(contentsOf: url))) ?? []
    }

    func add(_ r: SpeedTestResult) {
        results.append(r)
        if results.count > 200 { results.removeFirst(results.count - 200) }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try? e.encode(results).write(to: url, options: .atomic)
    }

    func clear() {
        results = []
        try? FileManager.default.removeItem(at: url)
    }
}

struct SignalView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SignalBridge.self) private var bridge
    @Environment(NetworkMonitor.self) private var network
    @State private var history = SpeedHistoryStore.shared
    @State private var ssid: String?
    @State private var bssid: String?
    @State private var address: WiFiAddress?
    @State private var routerRTTs: [RTTPoint] = []
    @State private var progress: SpeedTestProgress?
    @State private var reading = false
    @State private var message: String?
    @State private var location = LocationPermission()
    private let measurement = MeasurementService()

    var body: some View {
        NavigationStack {
            PageList {
                Section { gauge }

                Section {
                    #if os(iOS)
                    Button {
                        Task { await readSignal() }
                    } label: {
                        Label(reading ? "Waiting for the Shortcut…" : "Read Signal", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .disabled(reading || !settings.readsSignal)
                    #endif
                    Button {
                        Task { await runSpeedTest() }
                    } label: {
                        Label(progress == nil ? "Run Speed Test" : "Testing…", systemImage: "speedometer")
                    }
                    .disabled(progress != nil || !network.isWiFi)
                    if let p = progress {
                        ProgressView(value: p.fraction) {
                            HStack {
                                Text(p.phase.rawValue)
                                Spacer()
                                if let m = p.liveMbps { Text(Metric.download.format(m)).monospacedDigit() }
                            }
                        }
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if !network.isWiFi { NeedsWiFiText() }
                }

                if let last = history.results.last { Section("Last speed test") { SpeedResultView(result: last) } }

                Section("Router latency (live)") {
                    if routerRTTs.isEmpty {
                        Text("Measuring…").foregroundStyle(.secondary)
                    } else {
                        Chart(routerRTTs) { p in
                            LineMark(x: .value("Time", p.time), y: .value("ms", p.ms))
                                .interpolationMethod(.monotone)
                        }
                        .chartYAxisLabel("ms")
                        .frame(height: 120)
                        if let med = Stats.median(routerRTTs.map(\.ms)) {
                            Text("Median \(Metric.gatewayLatency.format(med)), jitter \(Metric.jitter.format(Stats.jitter(routerRTTs.map(\.ms)) ?? 0))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                let rssiHistory = bridge.history.filter { $0.rssi != nil }
                if rssiHistory.count >= 2 {
                    Section("Signal history") {
                        Chart(rssiHistory, id: \.timestamp) { r in
                            LineMark(x: .value("Time", r.timestamp), y: .value("dBm", r.rssi ?? 0))
                            PointMark(x: .value("Time", r.timestamp), y: .value("dBm", r.rssi ?? 0))
                        }
                        .chartYScale(domain: -95 ... -30)
                        .frame(height: 140)
                    }
                }

                if history.results.count >= 2 {
                    Section("Speed history") {
                        Chart {
                            ForEach(history.results, id: \.timestamp) { r in
                                if let d = r.downloadMbps {
                                    LineMark(x: .value("Time", r.timestamp), y: .value("Mbps", d), series: .value("Dir", "Download"))
                                        .foregroundStyle(by: .value("Dir", "Download"))
                                }
                                if let u = r.uploadMbps {
                                    LineMark(x: .value("Time", r.timestamp), y: .value("Mbps", u), series: .value("Dir", "Upload"))
                                        .foregroundStyle(by: .value("Dir", "Upload"))
                                }
                            }
                        }
                        .frame(height: 160)
                        Button("Clear History", role: .destructive) { history.clear() }
                    }
                }

                Section("Network") {
                    LabeledContent("Network", value: ssid ?? (location.isGranted ? "–" : "Needs location permission"))
                    LabeledContent("Access point (BSSID)", value: bssid ?? "–")
                    if let r = bridge.latest {
                        if let c = r.channel { LabeledContent("Channel", value: "\(c)" + (r.band.map { " (\($0.rawValue))" } ?? "")) }
                        if let s = r.standard { LabeledContent("Standard", value: s) }
                        if let tx = r.txRateMbps { LabeledContent("Link rate", value: Metric.txRate.format(tx)) }
                        if let n = r.noise { LabeledContent("Noise", value: "\(n) dBm") }
                        if let snr = r.snr { LabeledContent("Signal-to-noise", value: "\(snr) dB") }
                    }
                    LabeledContent("This device", value: address?.ip ?? "–")
                    LabeledContent("Router", value: NetworkInfo.routerAddress(settings: settings) ?? "–")
                    if let isp = history.results.last?.isp { LabeledContent("Internet provider", value: isp) }
                    if !location.isGranted {
                        Button("Allow Location Access") { location.request() }
                    }
                }
            }
            .navigationTitle("Signal")
            .task { await refreshNetwork() }
            .task { await pingLoop() }
            #if os(macOS)
            .task { await followSignal() }
            #endif
            .onChange(of: location.isGranted) { Task { await refreshNetwork() } }
            .refreshable { await refreshNetwork() }
        }
    }

    private var gauge: some View {
        let r = bridge.latest
        let bars = r?.bars(settings.grade) ?? 0
        let level = r?.rssi.map { settings.grade.level(forRSSI: $0) } ?? SignalGrade.Level(rawValue: bars) ?? SignalGrade.Level.none
        return VStack(spacing: 10) {
            SignalBarsView(bars: bars, estimated: r?.source == .estimated, size: 54)
            Text(r?.rssi.map { "\($0) dBm" } ?? "No measured reading")
                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
            if r != nil {
                Text(level.label).font(.headline)
                Text(level.advice).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Text(howToRead)
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let t = r?.timestamp {
                Text("Updated \(relative(t))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var howToRead: String {
        #if os(macOS)
        "This Mac isn't connected to a Wi-Fi network."
        #else
        settings.readsSignal ? "Tap Read Signal, or run the Shortcut." : "Set up the Shortcut in Settings to see signal strength in dBm."
        #endif
    }

    private func relative(_ time: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.dateTimeStyle = .named
        var now = Date()
        #if DEBUG
        if ScreenshotMode.isOn { now = ScreenshotMode.now }
        #endif
        return f.localizedString(for: time, relativeTo: now)
    }

    private func refreshNetwork() async {
        let w = await NetworkInfo.currentWiFi()
        ssid = w.ssid
        bssid = w.bssid.map(BSSID.normalize)
        address = NetworkInfo.wifiAddress()
    }

    #if os(macOS)
    /// A reading a second while the page is open.
    private func followSignal() async {
        #if DEBUG
        if ScreenshotMode.isOn { return }
        #endif
        while !Task.isCancelled {
            if let r = MacSignal.read() { bridge.deliver(r) }
            try? await Task.sleep(for: .seconds(1))
        }
    }
    #else
    private func readSignal() async {
        reading = true
        defer { reading = false }
        switch await measurement.readSignal() {
        case .measured: message = nil
        case .noReading: message = "No reading arrived. Check that the Shortcut is installed and named “\(settings.shortcutName)”."
        case .notRequested: break
        }
    }
    #endif

    private func runSpeedTest() async {
        message = nil
        let (m, _) = await measurement.measure(profile: .full, readSignal: false) { progress = $0 }
        progress = nil
        history.add(m.speed)
    }

    /// Pings the router once a second while the tab is visible.
    private func pingLoop() async {
        #if DEBUG
        if ScreenshotMode.isOn {
            routerRTTs = SampleData.routerRTTs
            return
        }
        #endif
        while !Task.isCancelled {
            if network.isWiFi, let router = NetworkInfo.routerAddress(settings: settings) {
                let r = await RouterPinger.ping(host: router, count: 1)
                if let v = r.rtts.first ?? nil {
                    routerRTTs.append(RTTPoint(time: Date(), ms: v))
                    if routerRTTs.count > 60 { routerRTTs.removeFirst() }
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

struct RTTPoint: Identifiable {
    let id = UUID()
    let time: Date
    let ms: Double
}

struct SpeedResultView: View {
    let result: SpeedTestResult

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                metric("Download", result.downloadMbps.map(Metric.download.format), "arrow.down.circle.fill", .blue)
                metric("Upload", result.uploadMbps.map(Metric.upload.format), "arrow.up.circle.fill", .purple)
            }
            GridRow {
                metric("Latency", result.latencyMs.map(Metric.latency.format), "timer", .orange)
                metric("Jitter", result.jitterMs.map(Metric.jitter.format), "waveform.path", .teal)
            }
            GridRow {
                metric("Under load", result.loadedLatencyMs.map(Metric.latency.format), "gauge.with.dots.needle.67percent", .red)
                metric("Router", result.gatewayLatencyMs.map(Metric.gatewayLatency.format), "wifi.router", .green)
            }
        }
        if let colo = result.serverColo {
            Text("Server: Cloudflare \(colo) · \(result.timestamp.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func metric(_ title: String, _ value: String?, _ icon: String, _ color: Color) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value ?? "–").font(.headline.monospacedDigit())
            }
        }
    }
}
