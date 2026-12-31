import Foundation

/// An emitter as heard so far: what's known about it, its smoothed level, and when it was last around.
public struct HeardEmitter: Identifiable, Sendable {
    public var emitter: Emitter
    public private(set) var filter = RSSIFilter()
    public private(set) var firstSeen: Date
    public private(set) var lastSeen: Date
    public private(set) var channel: Int?
    public private(set) var txPower: Int?

    public var id: String { emitter.id }
    /// The smoothed level in dBm. Nil for presence-only sources, and until the first usable reading.
    public var level: Double? { filter.value }

    init(_ emitter: Emitter, _ observation: EmitterObservation) {
        self.emitter = emitter
        firstSeen = observation.timestamp
        lastSeen = observation.timestamp
        add(emitter, observation)
    }

    mutating func add(_ latest: Emitter, _ observation: EmitterObservation) {
        // One Bluetooth advertisement carries the name and the next one doesn't, so keep what's already known.
        emitter.name = latest.name ?? emitter.name
        emitter.address = latest.address ?? emitter.address
        emitter.manufacturerData = latest.manufacturerData ?? emitter.manufacturerData
        emitter.ipAddress = latest.ipAddress ?? emitter.ipAddress
        for uuid in latest.serviceUUIDs where !emitter.serviceUUIDs.contains(uuid) { emitter.serviceUUIDs.append(uuid) }
        channel = observation.channel ?? channel
        txPower = observation.txPower ?? txPower
        lastSeen = max(lastSeen, observation.timestamp)
        if emitter.kind.hasSignalStrength, let rssi = observation.rssi, FindSession.isUsable(rssi) {
            filter.add(Double(rssi), at: observation.timestamp)
        }
    }
}

/// Everything the scanners have heard, one entry per emitter.
public struct EmitterCatalog: Sendable {
    public private(set) var heard: [String: HeardEmitter] = [:]

    public init() {}

    public mutating func record(_ emitter: Emitter, _ observation: EmitterObservation) {
        if heard[emitter.id] == nil {
            heard[emitter.id] = HeardEmitter(emitter, observation)
        } else {
            heard[emitter.id]?.add(emitter, observation)
        }
    }

    /// Drops radios that have gone quiet: phones and tags change their Bluetooth identity every few minutes, and the
    /// old ones would pile up. Network devices stay, since one that has gone offline is worth showing.
    public mutating func forget(quietSince cutoff: Date) {
        heard = heard.filter { $0.value.lastSeen >= cutoff || $0.value.emitter.kind == .networkHost }
    }

    public mutating func remove(_ kind: RadioKind) { heard = heard.filter { $0.value.emitter.kind != kind } }

    /// Loudest first. Levels are compared in 5 dB steps, so rows don't swap places with every reading.
    public func list(_ kinds: Set<RadioKind>) -> [HeardEmitter] {
        heard.values.filter { kinds.contains($0.emitter.kind) }.sorted { a, b in
            let la = a.level.map { ($0 / 5).rounded() } ?? -.infinity, lb = b.level.map { ($0 / 5).rounded() } ?? -.infinity
            if la != lb { return la > lb }
            if (a.emitter.name == nil) != (b.emitter.name == nil) { return a.emitter.name != nil }
            return (a.emitter.name ?? "", a.id) < (b.emitter.name ?? "", b.id)
        }
    }
}

/// Notices when a network device drops off or comes back, so unplugging things one at a time shows which is which.
public struct PresenceTracker: Sendable {
    public enum Change: Hashable, Sendable {
        case wentOffline(String)
        case cameBack(String)
    }

    /// One lost probe is common on a busy network, and sleeping devices miss several.
    public var missesBeforeOffline: Int
    private var misses: [String: Int] = [:]

    public init(missesBeforeOffline: Int = 3) { self.missesBeforeOffline = missesBeforeOffline }

    /// Records whether a device answered. Returns a change the moment it's certain; the first sighting isn't one.
    public mutating func record(_ id: String, answered: Bool) -> Change? {
        let before = misses[id]
        if answered {
            misses[id] = 0
            return (before ?? 0) >= missesBeforeOffline ? .cameBack(id) : nil
        }
        guard let before else { return nil } // Never seen, so it can't have left.
        misses[id] = before + 1
        return before + 1 == missesBeforeOffline ? .wentOffline(id) : nil
    }

    public func isOffline(_ id: String) -> Bool { (misses[id] ?? 0) >= missesBeforeOffline }
}
