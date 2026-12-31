import Darwin
import Foundation
import Network
import os
import WiFiMapperCore

/// Round trips to the router. Router latency isolates the Wi-Fi hop: if it's slow or jittery while the
/// internet test is slow too, the problem is the Wi-Fi, not the ISP.
enum RouterPinger {
    struct Result: Sendable {
        var rtts: [Double?]
        var medianMs: Double? { Stats.median(rtts.compactMap { $0 }) }
        var jitterMs: Double? { Stats.jitter(rtts.compactMap { $0 }) }
        var loss: Double? { rtts.isEmpty ? nil : Double(rtts.filter { $0 == nil }.count) / Double(rtts.count) }
    }

    /// ICMP echo, falling back to timing a TCP connection if ICMP isn't usable.
    static func ping(host: String, count: Int, interval: Duration = .milliseconds(150)) async -> Result {
        let icmp = await Task.detached(priority: .userInitiated) {
            ICMP.ping(host: host, count: count, interval: interval, timeout: 1.0)
        }.value
        if let icmp, icmp.contains(where: { $0 != nil }) { return Result(rtts: icmp) }
        var rtts: [Double?] = []
        for _ in 0..<count {
            rtts.append(await TCPProbe.connectTime(host: host, port: 80, timeout: .seconds(1)))
            try? await Task.sleep(for: interval)
        }
        return Result(rtts: rtts)
    }
}

/// ICMP echo over a SOCK_DGRAM socket, which iOS allows without privileges (as in Apple's SimplePing).
private enum ICMP {
    /// RTTs in ms, nil for lost pings; nil overall if the socket couldn't be used.
    static func ping(host: String, count: Int, interval: Duration, timeout: Double) -> [Double?]? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return nil }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let ident = UInt16.random(in: 1...UInt16.max)
        var out: [Double?] = []
        let intervalSeconds = Double(interval.components.seconds) + Double(interval.components.attoseconds) / 1e18

        for seq in 0..<count {
            let seqNo = UInt16(truncatingIfNeeded: seq)
            var packet = [UInt8](repeating: 0, count: 16)
            packet[0] = 8 // echo request
            packet[4] = UInt8(ident >> 8)
            packet[5] = UInt8(ident & 0xff)
            packet[6] = UInt8(seqNo >> 8)
            packet[7] = UInt8(seqNo & 0xff)
            for i in 8..<16 { packet[i] = UInt8(truncatingIfNeeded: i * 7) }
            let sum = checksum(packet)
            packet[2] = UInt8(sum >> 8)
            packet[3] = UInt8(sum & 0xff)

            let start = DispatchTime.now().uptimeNanoseconds
            let sent = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard sent == packet.count else {
                if seq == 0 { return nil }
                out.append(nil)
                continue
            }

            var rtt: Double?
            var buf = [UInt8](repeating: 0, count: 1500)
            while rtt == nil {
                let n = recv(fd, &buf, buf.count, 0)
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                if n < 0 || elapsed > timeout * 1000 { break }
                // Darwin may or may not include the IPv4 header on datagram ICMP sockets.
                var off = 0
                if n >= 20, buf[0] >> 4 == 4 { off = Int(buf[0] & 0x0f) * 4 }
                guard n - off >= 8, buf[off] == 0 else { continue } // echo reply
                // The kernel may rewrite the identifier on datagram sockets, so match on sequence only.
                let replySeq = UInt16(buf[off + 6]) << 8 | UInt16(buf[off + 7])
                if replySeq == seqNo { rtt = elapsed }
            }
            out.append(rtt)
            if seq < count - 1 { Thread.sleep(forTimeInterval: intervalSeconds) }
        }
        return out
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(sum)
    }
}

/// Times a TCP handshake. A refused connection still proves the host answered, so it counts.
enum TCPProbe {
    static func connectTime(host: String, port: UInt16, timeout: Duration) async -> Double? {
        await withCheckedContinuation { (c: CheckedContinuation<Double?, Never>) in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let start = DispatchTime.now().uptimeNanoseconds
            // The handshake, a failure and the timeout race on different queues; only the first may answer.
            let answered = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ value: Double?) {
                let isFirst = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard isFirst else { return }
                conn.cancel()
                c.resume(returning: value)
            }
            @Sendable func elapsed() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(elapsed())
                case .failed(let e), .waiting(let e):
                    if case .posix(let code) = e, code == .ECONNREFUSED { finish(elapsed()) } else { finish(nil) }
                case .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
            let ms = Int(timeout.components.seconds * 1000) + Int(timeout.components.attoseconds / 1_000_000_000_000_000)
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(ms)) { finish(nil) }
        }
    }
}
