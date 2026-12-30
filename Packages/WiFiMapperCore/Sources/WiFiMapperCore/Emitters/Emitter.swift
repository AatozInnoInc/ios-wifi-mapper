import Foundation

/// The kinds of transmitter the app can pick up. What each platform can actually hear differs: iOS sees only
/// the Wi-Fi network it's joined to and hides Bluetooth addresses; macOS scans every Wi-Fi network and finds
/// classic Bluetooth devices. See docs/architecture.md.
public enum RadioKind: String, Codable, CaseIterable, Sendable {
    case wifiAccessPoint
    case bluetoothLE
    case bluetoothClassic
    /// A device found on the local network (Bonjour, a port sweep or the ARP table). Presence only, no signal.
    case networkHost
    /// A plug-in radio receiver (software-defined radio). Not implemented yet.
    case sdr

    public var displayName: String {
        switch self {
        case .wifiAccessPoint: "Wi-Fi network"
        case .bluetoothLE: "Bluetooth LE"
        case .bluetoothClassic: "Bluetooth"
        case .networkHost: "Network device"
        case .sdr: "Radio receiver"
        }
    }

    /// Whether readings carry a signal strength the Find meter can follow.
    public var hasSignalStrength: Bool { self != .networkHost }
}

/// One transmitter, as identified by whatever the platform reveals about it.
public struct Emitter: Codable, Hashable, Identifiable, Sendable {
    public var kind: RadioKind
    /// Stable identity on this platform: a BSSID, an IP address, or on Apple platforms a Bluetooth LE
    /// peripheral UUID. That UUID is made up per app and is not the device's address.
    public var platformID: String
    /// The real hardware address, only when the platform reveals it. Never set from a BLE peripheral UUID.
    public var address: HardwareAddress?
    /// Advertised or Bonjour name, or the network name (SSID) for a Wi-Fi access point.
    public var name: String?
    /// BLE manufacturer-specific data, which starts with the little-endian Bluetooth company ID.
    public var manufacturerData: Data?
    public var serviceUUIDs: [String]
    public var ipAddress: String?

    public init(kind: RadioKind, platformID: String, address: HardwareAddress? = nil, name: String? = nil,
                manufacturerData: Data? = nil, serviceUUIDs: [String] = [], ipAddress: String? = nil) {
        self.kind = kind
        self.platformID = platformID
        self.address = address
        self.name = name
        self.manufacturerData = manufacturerData
        self.serviceUUIDs = serviceUUIDs
        self.ipAddress = ipAddress
    }

    public var id: String { "\(kind.rawValue)|\(platformID)" }

    public var bluetoothCompanyID: UInt16? {
        guard let d = manufacturerData, d.count >= 2 else { return nil }
        return UInt16(d[d.startIndex]) | UInt16(d[d.startIndex + 1]) << 8
    }

    /// From the address prefix when there is a factory address, otherwise from the Bluetooth company ID.
    public func maker(ouis: OUIRegistry = .shared, companies: BluetoothCompanyRegistry = .shared) -> String? {
        if let address, let m = ouis.maker(for: address) { return m }
        return bluetoothCompanyID.flatMap(companies.name(for:))
    }
}

/// One reading of an emitter.
public struct EmitterObservation: Codable, Hashable, Sendable {
    public var emitterID: String
    /// dBm, as measured by the radio. Nil for presence-only sources such as network devices.
    public var rssi: Int?
    public var timestamp: Date
    public var channel: Int?
    /// Advertised transmit power in dBm (Bluetooth LE), when the device includes it.
    public var txPower: Int?
    /// Where the scanning device was: an AR camera position, or a tap on the plan. Nil when unknown.
    public var position: WorldPoint?

    public init(emitterID: String, rssi: Int?, timestamp: Date = Date(), channel: Int? = nil,
                txPower: Int? = nil, position: WorldPoint? = nil) {
        self.emitterID = emitterID
        self.rssi = rssi
        self.timestamp = timestamp
        self.channel = channel
        self.txPower = txPower
        self.position = position
    }
}
