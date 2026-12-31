import Foundation

/// What the user is looking for: a hardware address (e.g. one another app showed them), a name, or both.
public struct FindTarget: Codable, Hashable, Sendable {
    public var address: HardwareAddress?
    public var name: String?

    public init(address: HardwareAddress? = nil, name: String? = nil) {
        self.address = address
        self.name = name
    }

    /// Reads what the user typed: an address if it parses as one, otherwise a name to search for.
    public init(query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = HardwareAddress(q) {
            self.init(address: a)
        } else {
            self.init(name: q.isEmpty ? nil : q)
        }
    }
}

/// Why an emitter might be the target. Each reason is shown to the user, so they can judge it and narrow
/// things down themselves.
public enum MatchReason: Hashable, Sendable {
    /// It reports exactly the target address.
    case sameAddress
    /// Its address is a few away from the target's. Makers usually number one product's radios consecutively.
    case neighbouringAddress(offset: Int)
    /// Only the last byte of the address differs.
    case sameAddressBlock
    /// Its name contains the last digits of the target address, as in "Bridge-3456".
    case nameHasAddressDigits(String)
    /// The target address appears inside its Bluetooth advertisement.
    case addressInAdvertisement
    /// Its name contains what the user typed.
    case nameMatches
    /// Made by the company the target address's prefix is registered to.
    case sameMaker(String)

    public var points: Int {
        switch self {
        case .sameAddress: 100
        case .neighbouringAddress: 60
        case .addressInAdvertisement: 60
        case .nameHasAddressDigits(let digits): digits.count >= 6 ? 50 : 30
        case .nameMatches: 40
        case .sameAddressBlock: 35
        case .sameMaker: 15
        }
    }

    public var explanation: String {
        switch self {
        case .sameAddress:
            "Same address"
        case .neighbouringAddress(let offset):
            "Address is \(abs(offset)) away: probably another radio in the same device"
        case .sameAddressBlock:
            "Address differs only in the last two digits"
        case .nameHasAddressDigits(let digits):
            "Name contains the address's last digits (\(digits))"
        case .addressInAdvertisement:
            "Its Bluetooth broadcast contains the address"
        case .nameMatches:
            "Name matches"
        case .sameMaker(let maker):
            "Same maker (\(maker))"
        }
    }
}

public struct MatchCandidate: Hashable, Identifiable, Sendable {
    public enum Confidence: Int, Comparable, Sendable {
        case possible, likely, certain
        public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
    }

    public var emitter: Emitter
    public var reasons: [MatchReason]

    public var id: String { emitter.id }
    public var score: Int { reasons.reduce(0) { $0 + $1.points } }

    public var confidence: Confidence {
        switch score {
        case 100...: .certain
        case 30...: .likely
        default: .possible
        }
    }
}

public enum EmitterMatcher {
    /// Emitters that could be the target, best first. Ties go to the stronger signal (`rssi`, keyed by
    /// emitter ID), since the nearest candidate is the easiest to check. Emitters with no reason are left out.
    public static func rank(_ target: FindTarget, among emitters: [Emitter], rssi: [String: Int] = [:],
                            ouis: OUIRegistry = .shared,
                            companies: BluetoothCompanyRegistry = .shared) -> [MatchCandidate] {
        emitters
            .map { MatchCandidate(emitter: $0, reasons: reasons(target, $0, ouis: ouis, companies: companies)) }
            .filter { !$0.reasons.isEmpty }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                let ra = rssi[a.id] ?? Int.min, rb = rssi[b.id] ?? Int.min
                if ra != rb { return ra > rb }
                return a.id < b.id
            }
    }

    public static func reasons(_ target: FindTarget, _ emitter: Emitter, ouis: OUIRegistry = .shared,
                               companies: BluetoothCompanyRegistry = .shared) -> [MatchReason] {
        var found: [MatchReason] = []

        if let wanted = target.address {
            if let address = emitter.address {
                if address == wanted {
                    found.append(.sameAddress)
                } else if let offset = address.offset(from: wanted), abs(offset) <= 4 {
                    found.append(.neighbouringAddress(offset: offset))
                } else if address.sharesBlock(with: wanted) {
                    found.append(.sameAddressBlock)
                }
            }
            if let name = emitter.name {
                let letters = String(name.uppercased().filter { $0.isLetter || $0.isNumber })
                if letters.contains(wanted.hexSuffix(6)) {
                    found.append(.nameHasAddressDigits(wanted.hexSuffix(6)))
                } else if letters.contains(wanted.hexSuffix(4)) {
                    found.append(.nameHasAddressDigits(wanted.hexSuffix(4)))
                }
            }
            if let data = emitter.manufacturerData {
                let bytes = [UInt8](data)
                if contains(bytes, wanted.bytes) || contains(bytes, wanted.bytes.reversed()) {
                    found.append(.addressInAdvertisement)
                }
            }
            if let wantedMaker = ouis.maker(for: wanted),
               let maker = emitter.maker(ouis: ouis, companies: companies),
               MakerName.same(wantedMaker, maker) {
                found.append(.sameMaker(wantedMaker))
            }
        }

        if let wantedName = target.name, let name = emitter.name,
           name.range(of: wantedName, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
            found.append(.nameMatches)
        }
        return found
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        return (0...(haystack.count - needle.count)).contains { haystack[$0..<($0 + needle.count)].elementsEqual(needle) }
    }
}
