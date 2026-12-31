import Darwin
import WiFiMapperCore

/// Hardware addresses of devices this Mac has lately talked to on its own network, by IP address. Since macOS 27 the
/// system leaves them out for apps without the Network Topology Observation entitlement, so an empty answer is normal.
/// iPhone and iPad have no supported way to ask.
enum NeighbourTable {
    static func read() -> [String: HardwareAddress] {
        // The newer request is the one that includes addresses; older systems only know the other.
        let entries = parse(dump(NET_RT_FLAGS_PRIV))
        return entries.isEmpty ? parse(dump(NET_RT_FLAGS)) : entries
    }

    private static func dump(_ request: Int32) -> [UInt8] {
        var mib = [CTL_NET, PF_ROUTE, 0, AF_INET, request, RTF_LLINFO]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        size += size / 4 // It can grow between the two calls.
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &bytes, &size, nil, 0) == 0 else { return [] }
        return Array(bytes.prefix(size))
    }

    /// Messages of a header, the IPv4 address (sockaddr_in) and the link address (sockaddr_dl), each padded to 4 bytes.
    static func parse(_ bytes: [UInt8]) -> [String: HardwareAddress] {
        var out: [String: HardwareAddress] = [:]
        let header = MemoryLayout<rt_msghdr>.size
        var start = 0
        while start + header <= bytes.count {
            let length = Int(bytes[start]) | Int(bytes[start + 1]) << 8
            guard length >= header, start + length <= bytes.count else { break }
            defer { start += length }
            let message = bytes[(start + header)..<(start + length)]
            let ip = message.startIndex
            guard message.count >= 8, message[ip + 1] == UInt8(AF_INET) else { continue }
            let link = ip + max(4, (Int(message[ip]) + 3) & ~3)
            guard link + 8 <= message.endIndex, message[link + 1] == UInt8(AF_LINK) else { continue }
            // An interface name can come first; its length is byte 5 and the address's is byte 6.
            let first = link + 8 + Int(message[link + 5])
            guard message[link + 6] == 6, first + 6 <= message.endIndex else { continue }
            let mac = Array(message[first..<(first + 6)])
            guard mac.contains(where: { $0 != 0 }), let address = HardwareAddress(bytes: mac), !address.isMulticast else { continue }
            out[message[(ip + 4)..<(ip + 8)].map(String.init).joined(separator: ".")] = address
        }
        return out
    }
}
