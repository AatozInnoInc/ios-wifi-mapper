import Foundation
import WiFiMapperCore

struct SpeedTestProgress: Sendable, Equatable {
    enum Phase: String, Sendable {
        case signal = "Reading signal"
        case latency = "Latency"
        case download = "Download"
        case upload = "Upload"
        case router = "Router"
        case done = "Done"
    }

    var phase: Phase
    /// 0…1 across the whole test.
    var fraction: Double
    /// The most recent throughput, for the live readout.
    var liveMbps: Double?
}

/// Collects the timing breakdown for one request.
private final class MetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _metrics: URLSessionTaskMetrics?

    var metrics: URLSessionTaskMetrics? {
        lock.lock()
        defer { lock.unlock() }
        return _metrics
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock()
        _metrics = metrics
        lock.unlock()
    }
}

/// Speed test against speed.cloudflare.com, following Cloudflare's own method: idle latency from empty
/// downloads, then growing transfers in parallel, reporting the 90th percentile of per-transfer rates.
/// Every timing excludes connection setup and the server's own processing time (`Server-Timing`).
final class CloudflareSpeedTest: @unchecked Sendable {
    /// Wi-Fi only: cellular would make a Wi-Fi survey meaningless.
    private static func makeSession(connections: Int) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.allowsCellularAccess = false
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = max(1, connections)
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 60
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }

    struct Timed: Sendable {
        var bytes: Int
        /// Seconds of transfer, per the direction's rule.
        var transfer: Double
        /// Milliseconds from request sent to first response byte, minus server time.
        var rttMs: Double
    }

    enum Direction { case down, up }

    /// One timed request. Download time is first byte → last byte; upload time is request start → first
    /// response byte, less server time (the body is sent before the server answers).
    private func timedRequest(_ session: URLSession, direction: Direction, bytes: Int) async -> Timed? {
        var request: URLRequest
        switch direction {
        case .down:
            request = URLRequest(url: CloudflareSpeedServer.downloadURL(bytes: bytes))
        case .up:
            request = URLRequest(url: CloudflareSpeedServer.uploadURL)
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(count: bytes)
        }
        request.timeoutInterval = bytes > 5_000_000 ? 30 : 10
        let collector = MetricsCollector()
        do {
            let (data, response) = try await session.data(for: request, delegate: collector)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let t = collector.metrics?.transactionMetrics.last,
                  let reqStart = t.requestStartDate, let resStart = t.responseStartDate else { return nil }
            let serverMs = CloudflareSpeedServer.serverTimingMs(http.value(forHTTPHeaderField: "Server-Timing")) ?? 0
            let rtt = max(0, resStart.timeIntervalSince(reqStart) * 1000 - serverMs)
            switch direction {
            case .down:
                let end = t.responseEndDate ?? resStart
                return Timed(bytes: data.count, transfer: end.timeIntervalSince(resStart), rttMs: rtt)
            case .up:
                return Timed(bytes: bytes, transfer: max(0, resStart.timeIntervalSince(reqStart) - serverMs / 1000), rttMs: rtt)
            }
        } catch {
            return nil
        }
    }

    /// Runs `count` transfers of `bytes`, at most `parallel` at a time.
    private func stage(_ session: URLSession, direction: Direction, bytes: Int, count: Int, parallel: Int,
                       onResult: @escaping @Sendable (Timed) -> Void) async -> [Timed] {
        await withTaskGroup(of: Timed?.self) { group in
            var started = 0
            var results: [Timed] = []
            while started < min(parallel, count) {
                group.addTask { await self.timedRequest(session, direction: direction, bytes: bytes) }
                started += 1
            }
            for await r in group {
                if let r {
                    results.append(r)
                    onResult(r)
                }
                if started < count && !Task.isCancelled {
                    group.addTask { await self.timedRequest(session, direction: direction, bytes: bytes) }
                    started += 1
                }
            }
            return results
        }
    }

    /// Latency probes every 250 ms until cancelled, on their own connection so they don't queue
    /// behind the transfers. Returns round trips in ms.
    private func probeWhileLoaded(_ session: URLSession) async -> [Double] {
        var rtts: [Double] = []
        while !Task.isCancelled {
            if let t = await timedRequest(session, direction: .down, bytes: 0) { rtts.append(t.rttMs) }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return rtts
    }

    func meta() async -> CloudflareMeta? {
        let session = Self.makeSession(connections: 1)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, _) = try? await session.data(from: CloudflareSpeedServer.metaURL) else { return nil }
        return CloudflareMeta.decode(data)
    }

    /// Runs the test. Gateway figures are filled in separately by the router pinger.
    func run(profile: SpeedTestProfile, progress: @escaping @Sendable (SpeedTestProgress) -> Void) async -> SpeedTestResult {
        let plan = SpeedTestPlan.plan(for: profile)
        let session = Self.makeSession(connections: plan.parallelStreams)
        let probeSession = Self.makeSession(connections: 1)
        defer {
            session.finishTasksAndInvalidate()
            probeSession.finishTasksAndInvalidate()
        }

        let totalSteps = Double(1 + plan.download.count + plan.upload.count)
        var step = 0.0
        func report(_ phase: SpeedTestProgress.Phase, _ live: Double? = nil) {
            progress(SpeedTestProgress(phase: phase, fraction: min(1, step / totalSteps), liveMbps: live))
        }

        var result = SpeedTestResult(profile: profile)
        async let metaTask = meta()

        // Idle latency.
        report(.latency)
        var rtts: [Double] = []
        for _ in 0..<plan.latencyProbes {
            if Task.isCancelled { break }
            if let t = await timedRequest(session, direction: .down, bytes: 0) { rtts.append(t.rttMs) }
        }
        result.latencyMs = Stats.median(rtts)
        result.jitterMs = Stats.jitter(rtts)
        step += 1

        // Download, with latency probes running alongside for loaded latency.
        if !plan.download.isEmpty {
            report(.download)
            let loadedProbe = Task { await self.probeWhileLoaded(probeSession) }
            var transfers: [TransferSample] = []
            for s in plan.download {
                if Task.isCancelled { break }
                let fraction = min(1, step / totalSteps)
                let rs = await stage(session, direction: .down, bytes: s.bytes, count: s.count, parallel: plan.parallelStreams) { t in
                    progress(SpeedTestProgress(phase: .download, fraction: fraction,
                                               liveMbps: TransferSample(bytes: t.bytes, duration: t.transfer).mbps))
                }
                transfers += rs.map { TransferSample(bytes: $0.bytes, duration: $0.transfer) }
                step += 1
                report(.download, Throughput.aggregate(transfers))
                if rs.contains(where: { $0.transfer > plan.stopAfterTransferSeconds }) { break }
            }
            loadedProbe.cancel()
            result.loadedLatencyMs = Stats.median(await loadedProbe.value)
            result.downloadMbps = Throughput.aggregate(transfers)
        }

        // Upload.
        if !plan.upload.isEmpty {
            report(.upload)
            var transfers: [TransferSample] = []
            for s in plan.upload {
                if Task.isCancelled { break }
                let fraction = min(1, step / totalSteps)
                let rs = await stage(session, direction: .up, bytes: s.bytes, count: s.count, parallel: plan.parallelStreams) { t in
                    progress(SpeedTestProgress(phase: .upload, fraction: fraction,
                                               liveMbps: TransferSample(bytes: t.bytes, duration: t.transfer).mbps))
                }
                transfers += rs.map { TransferSample(bytes: $0.bytes, duration: $0.transfer) }
                step += 1
                report(.upload, Throughput.aggregate(transfers))
                if rs.contains(where: { $0.transfer > plan.stopAfterTransferSeconds }) { break }
            }
            result.uploadMbps = Throughput.aggregate(transfers)
        }

        if let meta = await metaTask {
            result.serverColo = meta.colo
            result.isp = meta.asOrganization
        }
        result.timestamp = Date()
        return result
    }
}
