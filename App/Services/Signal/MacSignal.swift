import CoreWLAN
import WiFiMapperCore

/// Signal strength on the Mac, which tells apps directly: no Shortcut needed. macOS leaves out the network's name and
/// access point until the app has location access; the numbers come either way.
enum MacSignal {
    static var interfaceName: String? { CWWiFiClient.shared().interface()?.interfaceName }

    /// What the Mac hears right now. Nil when Wi-Fi is off or hasn't joined a network.
    static func read() -> SignalReading? {
        #if DEBUG
        if ScreenshotMode.isOn { return SampleData.signalHistory.last }
        #endif
        // macOS reports 0 dBm when there's no connection.
        guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn(), wifi.rssiValue() < 0 else { return nil }
        let noise = wifi.noiseMeasurement(), rate = wifi.transmitRate(), channel = wifi.wlanChannel()
        return SignalReading(source: .measured, rssi: wifi.rssiValue(), noise: noise < 0 ? noise : nil,
                             channel: channel?.channelNumber, txRateMbps: rate > 0 ? rate : nil,
                             standard: standard(wifi.activePHYMode().rawValue), ssid: wifi.ssid(), bssid: wifi.bssid(),
                             knownBand: channel.flatMap { band($0.channelBand) })
    }

    /// The middle one of five readings over about a second, since a single one can be off by several dB.
    static func measure() async -> SignalReading? {
        var readings: [SignalReading] = []
        for i in 0..<5 {
            if i > 0 { try? await Task.sleep(for: .milliseconds(200)) }
            if let r = read() { readings.append(r) }
        }
        return middle(readings)
    }

    /// A whole reading, not an average of fields, so its channel and access point belong to its dBm even if the Mac
    /// changed access points partway through.
    static func middle(_ readings: [SignalReading]) -> SignalReading? {
        let sorted = readings.sorted { ($0.rssi ?? 0) < ($1.rssi ?? 0) }
        return sorted.isEmpty ? nil : sorted[sorted.count / 2]
    }

    /// By number, because older SDKs and systems don't have a name for the newest.
    static func standard(_ mode: Int) -> String? {
        [1: "802.11a", 2: "802.11b", 3: "802.11g", 4: "802.11n", 5: "802.11ac", 6: "802.11ax", 7: "802.11be"][mode]
    }

    static func band(_ band: CWChannelBand) -> WiFiBand? {
        switch band {
        case .band2GHz: .ghz2_4
        case .band5GHz: .ghz5
        case .band6GHz: .ghz6
        default: nil
        }
    }
}
