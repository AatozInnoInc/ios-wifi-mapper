import CoreLocation
import Foundation
import WiFiMapperCore
#if os(macOS)
import CoreWLAN
#endif

/// Wi-Fi access points. A Mac hears every one around it. iPhone and iPad only ever tell an app about the one they've
/// joined, and its level comes from the Glowfield Signal shortcut.
@MainActor
final class AccessPointScanner: RadioScanner {
    let kinds: Set<RadioKind> = [.wifiAccessPoint]
    private(set) var status = RadioStatus.idle

    #if os(macOS)
    func sightings() -> AsyncStream<Sighting> {
        AsyncStream(bufferingPolicy: .bufferingNewest(500)) { continuation in
            let scanning = Task { @MainActor in
                while !Task.isCancelled {
                    // A scan holds its thread for a few seconds.
                    let found = await Task.detached(priority: .userInitiated) { Self.scan() }.value
                    status = Self.status(found)
                    for s in found ?? [] { continuation.yield(s) }
                    try? await Task.sleep(for: .seconds(found?.isEmpty == false ? 1 : 3))
                }
            }
            continuation.onTermination = { _ in scanning.cancel() }
        }
    }

    /// Nil when Wi-Fi is off. Empty when macOS withheld every access point's address, which it does without location access.
    private nonisolated static func scan() -> [Sighting]? {
        guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn(),
              let networks = try? wifi.scanForNetworks(withName: nil, includeHidden: true) else { return nil }
        return networks.compactMap { n in
            guard let text = n.bssid, let address = HardwareAddress(text) else { return nil }
            return Sighting(Emitter(kind: .wifiAccessPoint, platformID: address.description, address: address, name: n.ssid),
                            rssi: n.rssiValue < 0 ? n.rssiValue : nil, channel: n.wlanChannel?.channelNumber)
        }
    }

    private static func status(_ found: [Sighting]?) -> RadioStatus {
        guard let found else { return .blocked("Wi-Fi is off.") }
        if !found.isEmpty { return .listening }
        return CLLocationManager().authorizationStatus == .authorizedAlways
            ? .listening : .blocked("macOS hides nearby access points until Glowfield has location access.")
    }
    #else
    func sightings() -> AsyncStream<Sighting> {
        AsyncStream { continuation in
            let watching = Task { await SignalBridge.shared.watch() }
            let following = Task { @MainActor in
                var last: Date?
                while !Task.isCancelled {
                    let joined = await NetworkInfo.currentWiFi()
                    let reading = SignalBridge.shared.latest
                    if let text = joined.bssid, let address = HardwareAddress(text) {
                        // A level counts once, and only if it's from the access point the phone is on now.
                        let isNew = reading?.timestamp != last && reading?.bssid.flatMap { HardwareAddress($0) } == address
                        if isNew { last = reading?.timestamp }
                        continuation.yield(Sighting(
                            Emitter(kind: .wifiAccessPoint, platformID: address.description, address: address, name: joined.ssid),
                            rssi: isNew ? reading?.rssi : nil, channel: isNew ? reading?.channel : nil))
                        status = .listening
                    } else {
                        status = .blocked("Join a Wi-Fi network and allow location access to see its access point.")
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            continuation.onTermination = { _ in
                watching.cancel()
                following.cancel()
            }
        }
    }
    #endif
}
