import Foundation

/// dBm → bars and labels. Thresholds are the lower bound for each level.
public struct SignalGrade: Codable, Hashable, Sendable {
    public var excellent: Int
    public var good: Int
    public var fair: Int
    public var weak: Int

    public init(excellent: Int = -55, good: Int = -67, fair: Int = -75, weak: Int = -85) {
        self.excellent = excellent
        self.good = good
        self.fair = fair
        self.weak = weak
    }

    /// -67 dBm is the usual floor for video calls and streaming.
    public static let standard = SignalGrade()

    public enum Level: Int, Codable, Comparable, CaseIterable, Sendable {
        case none = 0, weak, fair, good, excellent

        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

        public var label: String {
            switch self {
            case .none: "No signal"
            case .weak: "Weak"
            case .fair: "Fair"
            case .good: "Good"
            case .excellent: "Excellent"
            }
        }

        public var advice: String {
            switch self {
            case .none: "Too weak to stay connected."
            case .weak: "Browsing may work; calls and video will struggle."
            case .fair: "Fine for browsing and music; HD video may buffer."
            case .good: "Good for video calls and streaming."
            case .excellent: "Strong enough for anything."
            }
        }
    }

    public func level(forRSSI rssi: Int) -> Level {
        if rssi >= excellent { return .excellent }
        if rssi >= good { return .good }
        if rssi >= fair { return .fair }
        if rssi >= weak { return .weak }
        return .none
    }

    public func bars(forRSSI rssi: Int) -> Int { level(forRSSI: rssi).rawValue }
}

public enum SNRQuality: Int, Comparable, Sendable {
    case poor, fair, good, excellent

    public static func < (a: SNRQuality, b: SNRQuality) -> Bool { a.rawValue < b.rawValue }

    public init(snr: Int) {
        switch snr {
        case 40...: self = .excellent
        case 25..<40: self = .good
        case 15..<25: self = .fair
        default: self = .poor
        }
    }
}

public enum WiFiBand: String, Codable, CaseIterable, Sendable {
    case ghz2_4 = "2.4 GHz"
    case ghz5 = "5 GHz"
    case ghz6 = "6 GHz"

    /// 20 MHz primary channels used in the 5 GHz band.
    static let fiveGHz: Set<Int> = Set([32, 36, 40, 44, 48, 52, 56, 60, 64, 68, 96]
        + Array(stride(from: 100, through: 144, by: 4)) + Array(stride(from: 149, through: 177, by: 4)))

    /// Infers the band from a channel number. 2.4 GHz (1–14) and 6 GHz (1, 5, 9…233) share numbers, and
    /// 149–177 exist in both 5 and 6 GHz; the common case wins (2.4 GHz, then 5 GHz). Pass `standard`
    /// ("802.11be"/"ax") to help: 6 GHz needs Wi-Fi 6E or later.
    public init?(channel: Int, standard: String? = nil) {
        switch channel {
        case 1...14:
            self = .ghz2_4
        case _ where WiFiBand.fiveGHz.contains(channel):
            self = .ghz5
        case 15...233 where channel % 4 == 1:
            self = .ghz6
        default:
            return nil
        }
    }
}

/// Bars from round-trip times and loss, for when no measured reading exists. A congested but strong link
/// looks the same as a weak one here, which is why it's always labelled as an estimate.
public enum SignalEstimator {
    public static func bars(gatewayLatencyMs: Double?, gatewayJitterMs: Double?, gatewayLoss: Double?,
                            downloadMbps: Double?) -> Int? {
        guard gatewayLatencyMs != nil || downloadMbps != nil else { return nil }
        var bars = 4
        if let rtt = gatewayLatencyMs {
            switch rtt {
            case ..<5: bars = 4
            case ..<15: bars = 3
            case ..<40: bars = 2
            case ..<100: bars = 1
            default: bars = 0
            }
        }
        if let jitter = gatewayJitterMs, jitter > 30 { bars -= 1 }
        if let loss = gatewayLoss {
            if loss > 0.25 { bars = min(bars, 0) } else if loss > 0.05 { bars = min(bars, 1) }
        }
        if let dl = downloadMbps {
            if dl < 1 { bars = min(bars, 0) } else if dl < 5 { bars = min(bars, 1) } else if dl < 20 { bars = min(bars, 2) }
        }
        return max(0, min(4, bars))
    }
}

/// Parses what the companion Shortcut sends. The App Intent receives typed fields, but the x-callback
/// route and the manual fallback pass text, which may be JSON, a URL query, or "Key: value" lines. Values
/// may carry units ("-61 dBm", "866 Mbps").
public enum ShortcutPayload {
    public static func parse(_ text: String, timestamp: Date = Date()) -> SignalReading? {
        let fields = keyValues(text)
        guard !fields.isEmpty else { return nil }

        func value(_ keys: String...) -> String? {
            for k in keys { if let v = fields[k], !v.isEmpty { return v } }
            return nil
        }
        func number(_ keys: String...) -> Double? {
            for k in keys { if let v = fields[k], let n = leadingNumber(v) { return n } }
            return nil
        }

        let rssi = number("rssi", "signalstrength", "signal")
        guard let rssi, rssi < 0, rssi > -120 else { return nil }
        let noise = number("noise").flatMap { $0 < 0 && $0 > -130 ? $0 : nil }
        return SignalReading(source: .measured,
                             rssi: Int(rssi.rounded()),
                             noise: noise.map { Int($0.rounded()) },
                             channel: number("channel", "channelnumber").map { Int($0) },
                             txRateMbps: number("txrate", "transmitrate"),
                             rxRateMbps: number("rxrate", "receiverate"),
                             standard: value("standard", "wifistandard"),
                             ssid: value("ssid", "networkname"),
                             bssid: value("bssid"),
                             timestamp: timestamp)
    }

    /// Lower-cased keys with spaces, dashes and underscores removed.
    static func keyValues(_ text: String) -> [String: String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func key(_ k: String) -> String {
            k.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var out: [String: String] = [:]
            for (k, v) in obj {
                if let s = v as? String { out[key(k)] = s } else if let n = v as? NSNumber { out[key(k)] = n.stringValue }
            }
            return out
        }
        var out: [String: String] = [:]
        if !trimmed.contains("\n"), trimmed.contains("="), let comps = URLComponents(string: "x:?" + trimmed) {
            for item in comps.queryItems ?? [] { out[key(item.name)] = item.value ?? "" }
            if !out.isEmpty { return out }
        }
        for line in trimmed.split(whereSeparator: \.isNewline) {
            guard let sep = line.firstIndex(where: { $0 == ":" || $0 == "=" }) else { continue }
            let k = key(String(line[..<sep]))
            let v = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            // A BSSID contains colons; only the first separator splits key from value.
            if !k.isEmpty { out[k] = v }
        }
        return out
    }

    static func leadingNumber(_ s: String) -> Double? {
        var chars = ""
        for c in s.trimmingCharacters(in: .whitespaces) {
            if c.isNumber || c == "." || (chars.isEmpty && (c == "-" || c == "−")) {
                chars.append(c == "−" ? "-" : c)
            } else if !chars.isEmpty {
                break
            }
        }
        return Double(chars)
    }
}
