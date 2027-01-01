import Foundation

/// Where a signal reading came from. iOS has no public RSSI API, so measured readings arrive through the
/// companion Shortcut ("Get Network Details"); otherwise the app estimates bars and shows no dBm.
public enum SignalSource: String, Codable, Sendable {
    case measured
    case estimated
}

public struct SignalReading: Codable, Hashable, Sendable {
    public var source: SignalSource
    /// dBm. Only set for measured readings.
    public var rssi: Int?
    /// dBm. Only set for measured readings.
    public var noise: Int?
    public var channel: Int?
    public var txRateMbps: Double?
    public var rxRateMbps: Double?
    /// e.g. "802.11ax".
    public var standard: String?
    public var ssid: String?
    public var bssid: String?
    /// Bars (0–4) for estimated readings, where there's no dBm.
    public var estimatedBars: Int?
    /// The band, when the system says which. The Shortcut only gives a channel, and 2.4, 5 and 6 GHz share numbers.
    public var knownBand: WiFiBand?
    public var timestamp: Date

    public init(source: SignalSource, rssi: Int? = nil, noise: Int? = nil, channel: Int? = nil,
                txRateMbps: Double? = nil, rxRateMbps: Double? = nil, standard: String? = nil,
                ssid: String? = nil, bssid: String? = nil, estimatedBars: Int? = nil,
                knownBand: WiFiBand? = nil, timestamp: Date = Date()) {
        self.source = source
        self.rssi = rssi
        self.noise = noise
        self.channel = channel
        self.txRateMbps = txRateMbps
        self.rxRateMbps = rxRateMbps
        self.standard = standard
        self.ssid = ssid
        self.bssid = bssid.map(BSSID.normalize)
        self.estimatedBars = estimatedBars
        self.knownBand = knownBand
        self.timestamp = timestamp
    }

    public var snr: Int? {
        guard let rssi, let noise else { return nil }
        return rssi - noise
    }

    public var band: WiFiBand? { knownBand ?? channel.flatMap { WiFiBand(channel: $0) } }

    /// Bars to show: from dBm when measured, the estimate otherwise.
    public func bars(_ grade: SignalGrade = .standard) -> Int {
        if let rssi { return grade.bars(forRSSI: rssi) }
        return estimatedBars ?? 0
    }
}

public enum BSSID {
    /// Lower-case, colon-separated, zero-padded ("0:1b:2c:…" or "001B2C…" → "00:1b:2c:…"). Text that isn't a
    /// hardware address is just lower-cased.
    public static func normalize(_ raw: String) -> String {
        HardwareAddress(raw)?.description ?? raw.lowercased()
    }
}

public enum SpeedTestProfile: String, Codable, CaseIterable, Sendable {
    /// About 6 s; for survey points.
    case quick
    /// About 20 s.
    case full
    /// Latency only, repeated while walking.
    case walk
}

public struct SpeedTestResult: Codable, Hashable, Sendable {
    public var profile: SpeedTestProfile
    public var downloadMbps: Double?
    public var uploadMbps: Double?
    /// Median idle round trip to the test server.
    public var latencyMs: Double?
    public var jitterMs: Double?
    /// Median round trip while the download is running.
    public var loadedLatencyMs: Double?
    /// Median round trip to the router (ICMP).
    public var gatewayLatencyMs: Double?
    public var gatewayJitterMs: Double?
    /// Fraction of gateway pings lost, 0–1.
    public var gatewayLoss: Double?
    /// Server location code, e.g. "SJC".
    public var serverColo: String?
    public var isp: String?
    public var timestamp: Date

    public init(profile: SpeedTestProfile, downloadMbps: Double? = nil, uploadMbps: Double? = nil,
                latencyMs: Double? = nil, jitterMs: Double? = nil, loadedLatencyMs: Double? = nil,
                gatewayLatencyMs: Double? = nil, gatewayJitterMs: Double? = nil, gatewayLoss: Double? = nil,
                serverColo: String? = nil, isp: String? = nil, timestamp: Date = Date()) {
        self.profile = profile
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.latencyMs = latencyMs
        self.jitterMs = jitterMs
        self.loadedLatencyMs = loadedLatencyMs
        self.gatewayLatencyMs = gatewayLatencyMs
        self.gatewayJitterMs = gatewayJitterMs
        self.gatewayLoss = gatewayLoss
        self.serverColo = serverColo
        self.isp = isp
        self.timestamp = timestamp
    }

    /// Extra latency under load: the bufferbloat measure.
    public var bufferbloatMs: Double? {
        guard let loadedLatencyMs, let latencyMs else { return nil }
        return max(0, loadedLatencyMs - latencyMs)
    }
}

public struct SurveySample: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The user stopped and ran a test here.
        case point
        /// Logged automatically while walking (latency only).
        case walk
    }

    public var id: UUID
    public var kind: Kind
    public var timestamp: Date
    /// Device position in the AR world when the sample was taken.
    public var position: WorldPoint
    public var signal: SignalReading?
    public var speed: SpeedTestResult?
    public var note: String?
    public var photoFilename: String?

    public init(id: UUID = UUID(), kind: Kind = .point, timestamp: Date = Date(), position: WorldPoint,
                signal: SignalReading? = nil, speed: SpeedTestResult? = nil, note: String? = nil,
                photoFilename: String? = nil) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.position = position
        self.signal = signal
        self.speed = speed
        self.note = note
        self.photoFilename = photoFilename
    }

    public var planPoint: PlanPoint { position.planPoint }
}

public struct AccessPoint: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case router, meshNode, extender

        public var displayName: String {
            switch self {
            case .router: "Router"
            case .meshNode: "Mesh node"
            case .extender: "Extender"
            }
        }
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var position: WorldPoint
    /// Radio MACs seen while standing next to it; used to tell which AP each sample was on.
    public var bssids: [String]
    /// True when the location was inferred from samples rather than marked in AR.
    public var isEstimated: Bool

    public init(id: UUID = UUID(), name: String, kind: Kind = .router, position: WorldPoint,
                bssids: [String] = [], isEstimated: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.position = position
        self.bssids = bssids.map(BSSID.normalize)
        self.isEstimated = isEstimated
    }

    public var planPoint: PlanPoint { position.planPoint }
}

/// Something that can be mapped on the floor plan.
/// One test point's result for one metric, ready to show.
public enum MetricReading: Hashable, Sendable {
    /// `level` is its place on the color scale, 0 (worst) to 1 (best).
    case value(String, level: Double)
    case estimate(bars: Int)
    case missing

    public var level: Double? {
        switch self {
        case .value(_, let level): level
        case .estimate(let bars): Double(bars) / 4
        case .missing: nil
        }
    }
}

public enum Metric: String, Codable, CaseIterable, Identifiable, Sendable {
    case rssi, snr, noise, txRate, download, upload, latency, jitter, bufferbloat, gatewayLatency

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rssi: "Signal strength"
        case .snr: "Signal-to-noise"
        case .noise: "Noise"
        case .txRate: "Link rate"
        case .download: "Download"
        case .upload: "Upload"
        case .latency: "Latency"
        case .jitter: "Jitter"
        case .bufferbloat: "Bufferbloat"
        case .gatewayLatency: "Router latency"
        }
    }

    public var unit: String {
        switch self {
        case .rssi, .noise: "dBm"
        case .snr: "dB"
        case .txRate, .download, .upload: "Mbps"
        case .latency, .jitter, .bufferbloat, .gatewayLatency: "ms"
        }
    }

    public var higherIsBetter: Bool {
        switch self {
        case .rssi, .snr, .txRate, .download, .upload: true
        case .noise, .latency, .jitter, .bufferbloat, .gatewayLatency: false
        }
    }

    /// Value range the colour ramp spans: (worst, best).
    public var colorRange: (worst: Double, best: Double) {
        switch self {
        case .rssi: (-90, -45)
        case .snr: (10, 45)
        case .noise: (-75, -100)
        case .txRate: (20, 1200)
        case .download: (5, 500)
        case .upload: (2, 200)
        case .latency: (120, 10)
        case .jitter: (40, 1)
        case .bufferbloat: (200, 5)
        case .gatewayLatency: (60, 2)
        }
    }

    /// Throughput spans orders of magnitude, so it's coloured on a log scale.
    public var isLogScale: Bool {
        switch self {
        case .txRate, .download, .upload: true
        default: false
        }
    }

    /// Whether the metric needs the companion Shortcut (a measured reading).
    public var needsMeasuredSignal: Bool {
        switch self {
        case .rssi, .snr, .noise, .txRate: true
        default: false
        }
    }

    public func value(of s: SurveySample) -> Double? {
        switch self {
        case .rssi: s.signal?.rssi.map(Double.init)
        case .snr: s.signal?.snr.map(Double.init)
        case .noise: s.signal?.noise.map(Double.init)
        case .txRate: s.signal?.txRateMbps
        case .download: s.speed?.downloadMbps
        case .upload: s.speed?.uploadMbps
        case .latency: s.speed?.latencyMs
        case .jitter: s.speed?.jitterMs
        case .bufferbloat: s.speed?.bufferbloatMs
        case .gatewayLatency: s.speed?.gatewayLatencyMs
        }
    }

    /// What to show for one test point.
    public func reading(of s: SurveySample) -> MetricReading {
        if let v = value(of: s) { return .value(format(v), level: normalized(v)) }
        // An estimate stands in for signal strength only, and never as a number of dBm.
        if self == .rssi, let bars = s.signal?.estimatedBars { return .estimate(bars: bars) }
        return .missing
    }

    public func format(_ v: Double) -> String {
        switch self {
        case .rssi, .noise, .snr: "\(Int(v.rounded())) \(unit)"
        case .download, .upload, .txRate: v >= 100 ? "\(Int(v.rounded())) \(unit)" : String(format: "%.1f", v) + " " + unit
        default: v >= 10 ? "\(Int(v.rounded())) \(unit)" : String(format: "%.1f", v) + " " + unit
        }
    }
}
