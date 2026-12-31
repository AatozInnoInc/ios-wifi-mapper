import Foundation
import WiFiMapperCore

/// Takes one complete measurement: signal (measured directly on a Mac or via the Shortcut, or estimated), speed test, and
/// router round trips.
@MainActor
final class MeasurementService {
    private let speedTest = CloudflareSpeedTest()
    private let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    struct Measurement {
        var signal: SignalReading?
        var speed: SpeedTestResult
    }

    enum SignalOutcome {
        case measured(SignalReading)
        /// The Shortcut didn't answer in time, or the Mac isn't on Wi-Fi; the sample falls back to an estimate.
        case noReading
        case notRequested
    }

    /// Gets a measured reading according to the user's preference.
    func readSignal() async -> SignalOutcome {
        #if os(macOS)
        return await MacSignal.measure().map { .measured($0) } ?? .noReading
        #else
        switch settings.signalSource {
        case .estimate:
            return .notRequested
        case .shortcut:
            if let r = await ShortcutRunner.measure(name: settings.shortcutName) { return .measured(r) }
            return .noReading
        case .handsFree:
            // A reading from the last few seconds counts: the user may have tapped before pressing Test.
            if let r = SignalBridge.shared.fresh(within: 5) { return .measured(r) }
            if let r = await SignalBridge.shared.next(timeout: .seconds(30)) { return .measured(r) }
            return .noReading
        }
        #endif
    }

    func measure(profile: SpeedTestProfile, readSignal wantSignal: Bool = true,
                 progress: @escaping @MainActor (SpeedTestProgress) -> Void) async -> (Measurement, SignalOutcome) {
        progress(SpeedTestProgress(phase: .signal, fraction: 0))
        let outcome: SignalOutcome = wantSignal ? await readSignal() : .notRequested

        var speed = await speedTest.run(profile: profile) { p in
            Task { @MainActor in progress(p) }
        }

        progress(SpeedTestProgress(phase: .router, fraction: 0.97))
        if let router = NetworkInfo.routerAddress(settings: settings) {
            let ping = await RouterPinger.ping(host: router, count: SpeedTestPlan.plan(for: profile).gatewayPings)
            speed.gatewayLatencyMs = ping.medianMs
            speed.gatewayJitterMs = ping.jitterMs
            speed.gatewayLoss = ping.loss
        }

        let wifi = await NetworkInfo.currentWiFi()
        var signal: SignalReading?
        if case .measured(var r) = outcome {
            if r.ssid == nil { r.ssid = wifi.ssid }
            if r.bssid == nil, let b = wifi.bssid { r.bssid = BSSID.normalize(b) }
            signal = r
        } else if let bars = SignalEstimator.bars(gatewayLatencyMs: speed.gatewayLatencyMs, gatewayJitterMs: speed.gatewayJitterMs,
                                                  gatewayLoss: speed.gatewayLoss, downloadMbps: speed.downloadMbps) {
            signal = SignalReading(source: .estimated, ssid: wifi.ssid, bssid: wifi.bssid, estimatedBars: bars)
        }
        progress(SpeedTestProgress(phase: .done, fraction: 1))
        return (Measurement(signal: signal, speed: speed), outcome)
    }

    /// The light measurement used while walking: router and server round trips only.
    func walkProbe() async -> SpeedTestResult {
        var result = await speedTest.run(profile: .walk) { _ in }
        if let router = NetworkInfo.routerAddress(settings: settings) {
            let ping = await RouterPinger.ping(host: router, count: 3, interval: .milliseconds(80))
            result.gatewayLatencyMs = ping.medianMs
            result.gatewayJitterMs = ping.jitterMs
            result.gatewayLoss = ping.loss
        }
        return result
    }
}
