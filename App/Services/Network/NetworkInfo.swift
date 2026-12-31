import CoreLocation
import Darwin
import Foundation
import Network
import Observation
import os
#if os(iOS)
import NetworkExtension
#endif

/// Whether the device is using Wi-Fi right now, and where its router is.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isConnected = false
    private(set) var isWiFi = false
    private let monitor = NWPathMonitor()
    /// Wi-Fi's own path, for its router: a VPN or a Mac's Ethernet cable can own the default one.
    private let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
        if ScreenshotMode.isOn {
            (isConnected, isWiFi) = (true, true)
            return
        }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi)
            Task { @MainActor in
                self?.isConnected = connected
                self?.isWiFi = wifi
            }
        }
        wifiMonitor.pathUpdateHandler = { path in
            let router = path.gateways.lazy.compactMap(Self.ipv4).first
            NetworkInfo.wifiRouter.withLock { $0 = router }
        }
        let queue = DispatchQueue(label: "NetworkMonitor")
        monitor.start(queue: queue)
        wifiMonitor.start(queue: queue)
    }
}

extension NetworkMonitor {
    nonisolated static func ipv4(_ endpoint: Network.NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint, case .ipv4(let address) = host else { return nil }
        // It can carry the interface: "192.168.1.1%en0".
        return "\(address)".split(separator: "%").first.map(String.init)
    }
}

struct WiFiAddress: Sendable {
    var ip: String
    var netmask: String

    /// The usual router address: the first host on the subnet (e.g. 192.168.1.1).
    var gatewayGuess: String? {
        var ipAddr = in_addr(), maskAddr = in_addr()
        guard inet_pton(AF_INET, ip, &ipAddr) == 1, inet_pton(AF_INET, netmask, &maskAddr) == 1 else { return nil }
        let network = UInt32(bigEndian: ipAddr.s_addr) & UInt32(bigEndian: maskAddr.s_addr)
        var gw = in_addr(s_addr: (network + 1).bigEndian)
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &gw, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: buf)
    }

    /// Every host address on a /24 or smaller subnet, for the device sweep.
    var subnetHosts: [String] {
        var ipAddr = in_addr(), maskAddr = in_addr()
        guard inet_pton(AF_INET, ip, &ipAddr) == 1, inet_pton(AF_INET, netmask, &maskAddr) == 1 else { return [] }
        let mask = UInt32(bigEndian: maskAddr.s_addr)
        // Larger subnets would mean thousands of probes; stick to the phone's /24.
        let effectiveMask = max(mask, 0xFFFF_FF00)
        let network = UInt32(bigEndian: ipAddr.s_addr) & effectiveMask
        let size = ~effectiveMask
        guard size >= 2 else { return [] }
        return (1..<size).compactMap { i in
            var a = in_addr(s_addr: (network + i).bigEndian)
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            return inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN)) == nil ? nil : String(cString: buf)
        }
    }
}

enum NetworkInfo {
    /// The router, as the system reports it for Wi-Fi. NetworkMonitor keeps it up to date.
    static let wifiRouter = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// SSID and BSSID. iOS and macOS only share these with apps that have location permission (and, on iOS, the
    /// Access Wi-Fi Information entitlement). Signal strength is never filled in here.
    static func currentWiFi() async -> (ssid: String?, bssid: String?) {
        #if DEBUG
        if ScreenshotMode.isOn { return (SampleData.ssid, SampleData.bssid) }
        #endif
        #if os(macOS)
        let reading = MacSignal.read()
        return (reading?.ssid, reading?.bssid)
        #else
        let network = await NEHotspotNetwork.fetchCurrent()
        return (network?.ssid, network?.bssid)
        #endif
    }

    /// en0 on iPhone and iPad; a Mac with an Ethernet port may use another.
    private static var wifiInterface: String {
        #if os(macOS)
        MacSignal.interfaceName ?? "en0"
        #else
        "en0"
        #endif
    }

    /// The Wi-Fi interface's IPv4 address.
    static func wifiAddress() -> WiFiAddress? {
        #if DEBUG
        if ScreenshotMode.isOn { return SampleData.address }
        #endif
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        let wifi = wifiInterface
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard String(cString: ifa.ifa_name) == wifi, let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = ifa.ifa_netmask else { continue }
            return WiFiAddress(ip: numericHost(addr), netmask: numericHost(mask))
        }
        return nil
    }

    private static func numericHost(_ sa: UnsafeMutablePointer<sockaddr>) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        return String(cString: host)
    }

    /// The router address to ping: the user's override, then the system's answer, then a guess from the subnet.
    @MainActor
    static func routerAddress(settings: AppSettings) -> String? {
        let manual = settings.routerAddress.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { return manual }
        return wifiRouter.withLock { $0 } ?? wifiAddress()?.gatewayGuess
    }
}

/// Location permission, which iOS and macOS require before they reveal the Wi-Fi network name and BSSID.
@MainActor
@Observable
final class LocationPermission: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var status: CLAuthorizationStatus

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var isGranted: Bool {
        #if DEBUG
        if ScreenshotMode.isOn { return true }
        #endif
        #if os(macOS)
        return status == .authorizedAlways
        #else
        return status == .authorizedWhenInUse || status == .authorizedAlways
        #endif
    }

    func request() { manager.requestWhenInUseAuthorization() }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in self.status = s }
    }
}
