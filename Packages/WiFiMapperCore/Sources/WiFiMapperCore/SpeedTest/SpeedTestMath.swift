import Foundation

public enum Stats {
    public static func mean(_ xs: [Double]) -> Double? {
        xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count)
    }

    /// Percentile with linear interpolation between ranks; `p` in 0...1.
    public static func percentile(_ xs: [Double], _ p: Double) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        let rank = max(0, min(1, p)) * Double(s.count - 1)
        let lo = Int(rank.rounded(.down)), hi = Int(rank.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (rank - Double(lo))
    }

    public static func median(_ xs: [Double]) -> Double? { percentile(xs, 0.5) }

    public static func standardDeviation(_ xs: [Double]) -> Double? {
        guard xs.count > 1, let m = mean(xs) else { return nil }
        return (xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1)).squareRoot()
    }

    /// Jitter as the mean absolute difference between consecutive samples (as RFC 3550 and most
    /// speed tests report it), in the order they were taken.
    public static func jitter(_ xs: [Double]) -> Double? {
        guard xs.count > 1 else { return nil }
        var total = 0.0
        for i in 1..<xs.count { total += abs(xs[i] - xs[i - 1]) }
        return total / Double(xs.count - 1)
    }
}

/// One timed transfer.
public struct TransferSample: Codable, Hashable, Sendable {
    public var bytes: Int
    /// Seconds from the first byte to the last, excluding connection setup and server think time.
    public var duration: Double

    public init(bytes: Int, duration: Double) {
        self.bytes = bytes
        self.duration = duration
    }

    public var mbps: Double { duration > 0 ? Double(bytes) * 8 / duration / 1_000_000 : 0 }
}

public enum Throughput {
    /// Aggregates per-transfer rates the way Cloudflare's test does: drop transfers too short to time
    /// reliably, then take the 90th percentile. Falls back to all transfers if every one is short.
    public static func aggregate(_ samples: [TransferSample], minDuration: Double = 0.01,
                                 percentile: Double = 0.9) -> Double? {
        let usable = samples.filter { $0.duration >= minDuration && $0.bytes > 0 }
        let pool = usable.isEmpty ? samples.filter { $0.duration > 0 && $0.bytes > 0 } : usable
        return Stats.percentile(pool.map(\.mbps), percentile)
    }
}

/// Which transfers to run for each profile. The runner (in the app) walks the stages in order and skips
/// the rest of a direction once a single transfer takes longer than `stopAfterTransferSeconds`, so slow
/// links don't spend minutes on 25 MB files.
public struct SpeedTestPlan: Sendable {
    public struct Stage: Hashable, Sendable {
        public var bytes: Int
        public var count: Int
    }

    public var latencyProbes: Int
    public var download: [Stage]
    public var upload: [Stage]
    public var parallelStreams: Int
    public var stopAfterTransferSeconds: Double
    public var gatewayPings: Int

    public static func plan(for profile: SpeedTestProfile) -> SpeedTestPlan {
        switch profile {
        case .quick:
            SpeedTestPlan(latencyProbes: 10,
                          download: [.init(bytes: 100_000, count: 2), .init(bytes: 1_000_000, count: 4),
                                     .init(bytes: 10_000_000, count: 4)],
                          upload: [.init(bytes: 100_000, count: 2), .init(bytes: 1_000_000, count: 4),
                                   .init(bytes: 5_000_000, count: 2)],
                          parallelStreams: 3, stopAfterTransferSeconds: 1.0, gatewayPings: 10)
        case .full:
            SpeedTestPlan(latencyProbes: 20,
                          download: [.init(bytes: 100_000, count: 4), .init(bytes: 1_000_000, count: 8),
                                     .init(bytes: 10_000_000, count: 6), .init(bytes: 25_000_000, count: 4)],
                          upload: [.init(bytes: 100_000, count: 4), .init(bytes: 1_000_000, count: 8),
                                   .init(bytes: 10_000_000, count: 4)],
                          parallelStreams: 4, stopAfterTransferSeconds: 2.5, gatewayPings: 20)
        case .walk:
            SpeedTestPlan(latencyProbes: 3, download: [], upload: [], parallelStreams: 1,
                          stopAfterTransferSeconds: 0, gatewayPings: 3)
        }
    }
}

/// Response of speed.cloudflare.com/meta. Every field is optional because the endpoint is undocumented.
public struct CloudflareMeta: Codable, Hashable, Sendable {
    public var clientIp: String?
    public var asOrganization: String?
    public var colo: String?
    public var city: String?
    public var country: String?

    public static func decode(_ data: Data) -> CloudflareMeta? {
        try? JSONDecoder().decode(CloudflareMeta.self, from: data)
    }
}

public enum CloudflareSpeedServer {
    public static let base = URL(string: "https://speed.cloudflare.com")!
    public static func downloadURL(bytes: Int) -> URL {
        URL(string: "\(base.absoluteString)/__down?bytes=\(bytes)")!
    }
    public static let uploadURL = URL(string: "https://speed.cloudflare.com/__up")!
    public static let metaURL = URL(string: "https://speed.cloudflare.com/meta")!

    /// The server's own processing time, from the `Server-Timing: cfRequestDuration;dur=12.3` header, in ms.
    /// It's subtracted from measured round trips so latency reflects the network only.
    public static func serverTimingMs(_ header: String?) -> Double? {
        guard let header else { return nil }
        for part in header.split(separator: ",") {
            let fields = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.first?.lowercased() == "cfrequestduration" else { continue }
            for f in fields.dropFirst() where f.lowercased().hasPrefix("dur=") {
                return Double(f.dropFirst(4))
            }
        }
        return nil
    }
}
