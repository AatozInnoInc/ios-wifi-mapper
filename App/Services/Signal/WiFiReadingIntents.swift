import AppIntents
import Foundation
import WiFiMapperCore

/// Called by the companion Shortcut after "Get Network Details", with each field wired to a parameter.
/// It runs inside the app's process without opening it, so an AR session keeps running.
struct LogWiFiReadingIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Wi-Fi Reading"
    static var description = IntentDescription(
        "Sends the current Wi-Fi signal details to WiFi Mapper. Use it after the \"Get Network Details\" action.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "RSSI (dBm)")
    var rssi: Int

    @Parameter(title: "Noise (dBm)")
    var noise: Int?

    @Parameter(title: "Channel")
    var channel: Int?

    @Parameter(title: "TX Rate (Mbps)")
    var txRate: Double?

    @Parameter(title: "RX Rate (Mbps)")
    var rxRate: Double?

    @Parameter(title: "Wi-Fi Standard")
    var standard: String?

    @Parameter(title: "BSSID")
    var bssid: String?

    @Parameter(title: "Network Name")
    var ssid: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        guard rssi < 0, rssi > -120 else { return .result() }
        SignalBridge.shared.deliver(SignalReading(
            source: .measured, rssi: rssi, noise: noise.flatMap { $0 < 0 ? $0 : nil }, channel: channel,
            txRateMbps: txRate, rxRateMbps: rxRate, standard: standard, ssid: ssid, bssid: bssid))
        return .result()
    }
}

/// The simpler variant: the Shortcut passes everything as one block of text (a dictionary, or
/// "Key: value" lines), which the app parses.
struct LogWiFiDetailsTextIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Wi-Fi Details (Text)"
    static var description = IntentDescription(
        "Sends Wi-Fi details to WiFi Mapper as text, e.g. a dictionary with RSSI, Noise, Channel and BSSID.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Details")
    var details: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard let reading = ShortcutPayload.parse(details) else { return .result(value: false) }
        SignalBridge.shared.deliver(reading)
        return .result(value: true)
    }
}
