import AppIntents
import WiFiMapperCore

/// The Glowfield Signal shortcut calls this in a loop, each time with fresh results of "Get Network Details". It runs
/// inside the app without opening it. The answer is how many seconds to wait before the next round: nothing means stop.
///
/// The shortcut names this type and its parameters (scripts/make-shortcut.py), so renaming any of them breaks the shortcut
/// people have already added.
struct SendWiFiSignalIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Wi-Fi Signal"
    static let description = IntentDescription("Gives Glowfield the Wi-Fi details from “Get Network Details”. The Glowfield Signal shortcut uses it.")
    static let openAppWhenRun = false

    @Parameter(title: "Details", description: "One detail per line, such as “RSSI: -61”.")
    var details: String

    @Parameter(title: "Run", description: "A number that stays the same while the shortcut runs.")
    var run: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int?> {
        if let reading = ShortcutPayload.parse(details) {
            SignalBridge.shared.deliver(reading)
            if !AppSettings.shared.hasLiveSignal { AppSettings.shared.hasLiveSignal = true }
        }
        return .result(value: SignalBridge.shared.pause(run: run))
    }
}
