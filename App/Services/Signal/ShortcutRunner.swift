import UIKit
import WiFiMapperCore

/// Runs the companion Shortcut through the Shortcuts x-callback-url API. Shortcuts comes to the front for a
/// moment, the Shortcut hands the reading to `LogWiFiReadingIntent`, then x-success brings the app back.
@MainActor
enum ShortcutRunner {
    static var isShortcutsInstalled: Bool {
        UIApplication.shared.canOpenURL(URL(string: "shortcuts://")!)
    }

    static func runURL(name: String) -> URL? {
        var c = URLComponents()
        c.scheme = "shortcuts"
        c.host = "x-callback-url"
        c.path = "/run-shortcut"
        c.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "x-success", value: "wifimapper://shortcut-done"),
            URLQueryItem(name: "x-cancel", value: "wifimapper://shortcut-cancel"),
            URLQueryItem(name: "x-error", value: "wifimapper://shortcut-error"),
        ]
        return c.url
    }

    /// Runs the Shortcut and waits for the reading it sends. Nil if Shortcuts isn't available, the
    /// Shortcut is missing, or nothing arrives within `timeout`.
    static func measure(name: String, timeout: Duration = .seconds(20)) async -> SignalReading? {
        guard let url = runURL(name: name) else { return nil }
        let bridge = SignalBridge.shared
        async let reading = bridge.next(timeout: timeout)
        let opened = await UIApplication.shared.open(url)
        guard opened else {
            return nil
        }
        return await reading
    }

    /// The companion Shortcut's iCloud share link. Shortcuts can only be authored on a device, so this is
    /// filled in after the Shortcut is built and shared once (see docs/shortcut.md). Until then the setup
    /// screen shows the manual build steps only.
    static let installURL: URL? = nil
}
