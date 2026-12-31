import Darwin
import Foundation
import Network
import Observation
import WiFiMapperCore

/// Finds devices on the local network: Bonjour services, plus a sweep of the /24 for hosts that answer
/// on common ports. Then keeps checking on them, so unplugging something shows which one it was.
@MainActor
@Observable
final class DeviceScanner {
    struct Service: Identifiable, Hashable {
        var name: String
        var type: String
        var id: String { "\(type)|\(name)" }

        var kind: String {
            switch type {
            case "_airplay._tcp", "_raop._tcp": "AirPlay"
            case "_googlecast._tcp": "Chromecast"
            case "_ipp._tcp", "_printer._tcp": "Printer"
            case "_smb._tcp": "File sharing"
            case "_hap._tcp": "HomeKit"
            case "_companion-link._tcp": "Apple device"
            case "_sonos._tcp": "Sonos"
            case "_spotify-connect._tcp": "Spotify Connect"
            case "_ssh._tcp": "SSH"
            case "_matter._tcp": "Matter"
            case "_http._tcp": "Web interface"
            default: type
            }
        }
    }

    struct Host: Identifiable, Hashable {
        var ip: String
        var hostname: String?
        var port: UInt16
        var rttMs: Double
        /// Mac only, and only when macOS allows it (NeighbourTable).
        var address: HardwareAddress?
        var id: String { ip }

        var emitter: Emitter { Emitter(kind: .networkHost, platformID: ip, address: address, name: hostname, ipAddress: ip) }
        var maker: String? { address.flatMap(OUIRegistry.shared.maker(for:)) }
        /// The most lasting thing known about it, since routers hand out IPs anew.
        var lastingID: String { address?.description ?? hostname ?? ip }
    }

    struct Change: Identifiable, Hashable {
        let id = UUID()
        var name: String
        var isBack: Bool
        var time: Date
    }

    static let serviceTypes = ["_airplay._tcp", "_raop._tcp", "_googlecast._tcp", "_ipp._tcp", "_printer._tcp", "_smb._tcp",
                               "_hap._tcp", "_companion-link._tcp", "_sonos._tcp", "_spotify-connect._tcp", "_ssh._tcp",
                               "_device-info._tcp", "_workstation._tcp", "_matter._tcp", "_http._tcp"]
    /// Web, HTTPS, Apple lockdown (iPhones/iPads), Chromecast, SMB, printers, Sonos.
    nonisolated static let probePorts: [UInt16] = [80, 443, 62078, 8008, 445, 9100, 1400]

    private(set) var services: [Service] = []
    private(set) var hosts: [Host] = []
    private(set) var scanning = false
    private(set) var progress = 0.0
    private(set) var offline: Set<String> = []
    /// Newest first.
    private(set) var changes: [Change] = []
    private var located: Set<String> = []
    @ObservationIgnored private var presence = PresenceTracker()
    /// The network the hosts are on. Every home has a 192.168.1.20, so a mark only counts on the network it was made on.
    /// Nil when the system won't say, and then marks last until the next scan.
    @ObservationIgnored private var networkName: String?
    private nonisolated static let locatedKey = "locatedDevices"
    @ObservationIgnored private var browsers: [NWBrowser] = []

    init() {
        #if DEBUG
        if ScreenshotMode.isOn {
            (hosts, services, changes) = (SampleData.hosts, SampleData.services, SampleData.changes)
            offline = ["192.168.1.44"]
            located = ["Living-Room-TV.example"]
        }
        #endif
    }

    func isLocated(_ host: Host) -> Bool { located.contains(host.lastingID) }

    func setLocated(_ host: Host, _ isLocated: Bool) {
        if isLocated { located.insert(host.lastingID) } else { located.remove(host.lastingID) }
        #if DEBUG
        if ScreenshotMode.isOn { return }
        #endif
        if let networkName { Self.saveLocated(located, on: networkName) }
    }

    nonisolated static func savedLocated(on network: String, in store: UserDefaults = .standard) -> Set<String> {
        Set((store.dictionary(forKey: locatedKey)?[network] as? [String]) ?? [])
    }

    nonisolated static func saveLocated(_ ids: Set<String>, on network: String, in store: UserDefaults = .standard) {
        var all = store.dictionary(forKey: locatedKey) ?? [:]
        all[network] = ids.isEmpty ? nil : ids.sorted()
        store.set(all, forKey: locatedKey)
    }

    /// Checks every few seconds that each device still answers where it did before. Runs until cancelled.
    func watch() async {
        #if DEBUG
        if ScreenshotMode.isOn { return }
        #endif
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            guard !scanning, !hosts.isEmpty, NetworkInfo.wifiAddress() != nil else { continue }
            let answers = await withTaskGroup(of: (Host, Bool).self) { group in
                for h in hosts {
                    group.addTask { (h, await TCPProbe.connectTime(host: h.ip, port: h.port, timeout: .seconds(1)) != nil) }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            // With nothing answering, it's this device that has lost the network, not everything on it.
            guard !Task.isCancelled, !scanning, answers.contains(where: \.1) else { continue }
            for (host, answered) in answers { note(host, answered: answered) }
        }
    }

    private func note(_ host: Host, answered: Bool) {
        let change = presence.record(host.ip, answered: answered)
        if presence.isOffline(host.ip) { offline.insert(host.ip) } else { offline.remove(host.ip) }
        guard let change else { return }
        let isBack = if case .cameBack = change { true } else { false }
        changes.insert(Change(name: host.hostname ?? host.ip, isBack: isBack, time: Date()), at: 0)
        if changes.count > 20 { changes.removeLast() }
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        services = []
        hosts = []
        progress = 0
        offline = []
        changes = []
        presence = PresenceTracker()
        networkName = await NetworkInfo.currentWiFi().ssid
        located = networkName.map { Self.savedLocated(on: $0) } ?? []
        startBrowsing()
        await sweep()
        stopBrowsing()
        #if os(macOS)
        // The sweep has just made the Mac talk to every device, so the table is as full as it gets.
        let neighbours = NeighbourTable.read()
        for i in hosts.indices { hosts[i].address = neighbours[hosts[i].ip] }
        #endif
        for h in hosts { _ = presence.record(h.ip, answered: true) }
        scanning = false
    }

    private func startBrowsing() {
        for type in Self.serviceTypes {
            let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            b.browseResultsChangedHandler = { [weak self] results, _ in
                let found = results.compactMap { r -> Service? in
                    if case .service(let name, let t, _, _) = r.endpoint { return Service(name: name, type: t) }
                    return nil
                }
                Task { @MainActor in
                    guard let self else { return }
                    for s in found where !self.services.contains(s) { self.services.append(s) }
                    self.services.sort { ($0.kind, $0.name) < ($1.kind, $1.name) }
                }
            }
            b.start(queue: .main)
            browsers.append(b)
        }
    }

    private func stopBrowsing() {
        browsers.forEach { $0.cancel() }
        browsers = []
    }

    private func sweep() async {
        guard let addr = NetworkInfo.wifiAddress() else { return }
        let targets = addr.subnetHosts.filter { $0 != addr.ip }
        let total = Double(max(targets.count, 1))
        var done = 0.0
        await withTaskGroup(of: Host?.self) { group in
            // At most 32 probes in flight.
            var nextIndex = 0
            while nextIndex < min(32, targets.count) {
                let ip = targets[nextIndex]
                group.addTask { await Self.probe(ip) }
                nextIndex += 1
            }
            for await h in group {
                done += 1
                progress = done / total
                if let h {
                    hosts.append(h)
                    hosts.sort { Self.ipSortKey($0.ip) < Self.ipSortKey($1.ip) }
                }
                if nextIndex < targets.count {
                    let ip = targets[nextIndex]
                    group.addTask { await Self.probe(ip) }
                    nextIndex += 1
                }
            }
        }
    }

    private nonisolated static func probe(_ ip: String) async -> Host? {
        for port in probePorts {
            if let rtt = await TCPProbe.connectTime(host: ip, port: port, timeout: .milliseconds(300)) {
                return Host(ip: ip, hostname: reverseName(ip), port: port, rttMs: rtt)
            }
        }
        return nil
    }

    /// Reverse lookup; on home networks this often gives "Living-Room-TV.local" or the router's name.
    private nonisolated static func reverseName(_ ip: String) -> String? {
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, ip, &sa.sin_addr) == 1 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc = withUnsafePointer(to: &sa) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
            }
        }
        return rc == 0 ? String(cString: host) : nil
    }

    private static func ipSortKey(_ ip: String) -> Int {
        Int(ip.split(separator: ".").last ?? "") ?? 0
    }
}
