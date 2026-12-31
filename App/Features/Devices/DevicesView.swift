import Darwin
import Network
import Observation
import SwiftUI

/// Finds devices on the local network: Bonjour services, plus a sweep of the /24 for hosts that answer
/// on common ports.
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
        var id: String { ip }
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
    @ObservationIgnored private var browsers: [NWBrowser] = []

    init() {
        #if DEBUG
        if ScreenshotMode.isOn { (hosts, services) = (SampleData.hosts, SampleData.services) }
        #endif
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        services = []
        hosts = []
        progress = 0
        startBrowsing()
        await sweep()
        stopBrowsing()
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

struct DevicesView: View {
    @Environment(NetworkMonitor.self) private var network
    @Environment(AppSettings.self) private var settings
    @State private var scanner = DeviceScanner()

    var body: some View {
        NavigationStack {
            PageList {
                Section {
                    Button {
                        Task { await scanner.scan() }
                    } label: {
                        Label(scanner.scanning ? "Scanning…" : "Scan Network", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .disabled(scanner.scanning || !network.isWiFi)
                    if scanner.scanning { ProgressView(value: scanner.progress) }
                } footer: {
                    Text("Lists devices that announce themselves (Bonjour) or answer on common ports. Many phones and smart devices stay silent, so the real count is usually higher.")
                }

                if !scanner.hosts.isEmpty {
                    Section("\(scanner.hosts.count) responding devices") {
                        ForEach(scanner.hosts) { h in
                            HStack {
                                Image(systemName: icon(for: h)).frame(width: 24).foregroundStyle(.tint)
                                VStack(alignment: .leading) {
                                    Text(h.hostname ?? h.ip).font(.subheadline)
                                    Text(h.hostname == nil ? portName(h.port) : "\(h.ip) · \(portName(h.port))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(String(format: "%.0f ms", h.rttMs)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !scanner.services.isEmpty {
                    Section("Services") {
                        ForEach(scanner.services) { s in
                            VStack(alignment: .leading) {
                                Text(s.name).font(.subheadline)
                                Text(s.kind).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Devices")
        }
    }

    private func icon(for h: DeviceScanner.Host) -> String {
        if h.ip == NetworkInfo.routerAddress(settings: settings) { return "wifi.router" }
        switch h.port {
        case 62078: return "iphone"
        case 8008: return "tv"
        case 9100: return "printer"
        case 1400: return "hifispeaker"
        case 445: return "externaldrive.connected.to.line.below"
        default: return "desktopcomputer"
        }
    }

    private func portName(_ p: UInt16) -> String {
        switch p {
        case 80: "Web"
        case 443: "HTTPS"
        case 62078: "Apple device"
        case 8008: "Chromecast"
        case 445: "File sharing"
        case 9100: "Printer"
        case 1400: "Sonos"
        default: "Port \(p)"
        }
    }
}
