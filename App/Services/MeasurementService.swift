import Foundation
import WiFiMapperCore

/// Takes one complete measurement: signal (measured by the Mac or the shortcut, or estimated), speed test, and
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
        /// The shortcut stopped sending, or the Mac isn't on Wi-Fi; the sample falls back to an estimate.
        case noReading
        /// Live signal isn't set up.
        case notRequested
    }

    /// A measured reading, if this device can give one.
    func readSignal() async -> SignalOutcome {
        #if os(macOS)
        return await MacSignal.measure().map { .measured($0) } ?? .noReading
        #else
        // While the shortcut runs they arrive about once a second.
        if let r = SignalBridge.shared.fresh(within: 1.5) { return .measured(r) }
        guard settings.hasLiveSignal else { return .notRequested }
        return await SignalBridge.shared.next(timeout: .seconds(6)).map { .measured($0) } ?? .noReading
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
