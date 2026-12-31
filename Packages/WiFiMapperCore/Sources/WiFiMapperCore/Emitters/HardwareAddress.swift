import Foundation

/// A hardware (MAC) address. 48-bit addresses (EUI-48) belong to Ethernet, Wi-Fi and Bluetooth radios;
/// 64-bit ones (EUI-64) to IEEE 802.15.4 radios such as Thread and Zigbee. Prints as lower-case
/// colon-separated hex, the same form `BSSID.normalize` produces.
public struct HardwareAddress: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let bytes: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count == 6 || bytes.count == 8 else { return nil }
        self.bytes = bytes
    }

    /// Parses the usual spellings: `00AAFD123456`, `00:aa:fd:12:34:56`, `00-AA-FD-12-34-56`,
    /// `00aa.fd12.3456`, single-digit groups such as `0:aa:fd:12:34:56`, and the 64-bit equivalents.
    /// IP addresses and anything else return nil.
    public init?(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespaces)
        let separators: Set<Character> = [":", "-", ".", " "]
        var out: [UInt8] = []
        if s.contains(where: { separators.contains($0) }) {
            for group in s.split(omittingEmptySubsequences: false, whereSeparator: { separators.contains($0) }) {
                guard group.allSatisfy(Self.isHexDigit) else { return nil }
                switch group.count {
                case 1, 2:
                    out.append(UInt8(group, radix: 16)!)
                case 4: // dotted groups of two bytes
                    out.append(UInt8(group.prefix(2), radix: 16)!)
                    out.append(UInt8(group.suffix(2), radix: 16)!)
                default:
                    return nil
                }
            }
        } else {
            guard s.count == 12 || s.count == 16, s.allSatisfy(Self.isHexDigit) else { return nil }
            var i = s.startIndex
            while i < s.endIndex {
                let j = s.index(i, offsetBy: 2)
                out.append(UInt8(s[i..<j], radix: 16)!)
                i = j
            }
        }
        self.init(bytes: out)
    }

    public static func < (a: HardwareAddress, b: HardwareAddress) -> Bool {
        a.bytes.lexicographicallyPrecedes(b.bytes)
    }

    /// `00:aa:fd:12:34:56`.
    public var description: String { bytes.map { Self.hex($0) }.joined(separator: ":") }

    /// `00AAFD123456`, the form many apps and labels print.
    public var compact: String { bytes.map { Self.hex($0) }.joined().uppercased() }

    public var isExtended: Bool { bytes.count == 8 }

    /// The maker's IEEE prefix, e.g. `00AAFD`. Meaningless when the address is locally administered.
    public var oui: String { bytes.prefix(3).map { Self.hex($0) }.joined().uppercased() }

    /// Set by software rather than burned in at the factory. This covers phones' private
    /// (randomized) Wi-Fi addresses and Bluetooth random addresses, so the prefix names no maker.
    public var isLocallyAdministered: Bool { bytes[0] & 0x02 != 0 }

    /// A group address (e.g. multicast), never a single device.
    public var isMulticast: Bool { bytes[0] & 0x01 != 0 }

    /// Which kinds of radio use an address of this length.
    public var radioHint: String {
        isExtended ? "802.15.4 radio, such as Thread or Zigbee" : "Ethernet, Wi-Fi or Bluetooth"
    }

    /// The last `count` hex digits, upper-case: what devices often append to their advertised names.
    public func hexSuffix(_ count: Int) -> String { String(compact.suffix(count)) }

    /// How far apart two addresses are, when they share everything but the last three bytes; nil
    /// otherwise. Makers usually give one product's radios (Wi-Fi, Bluetooth, Ethernet) consecutive addresses.
    public func offset(from other: HardwareAddress) -> Int? {
        guard bytes.count == other.bytes.count, bytes.dropLast(3) == other.bytes.dropLast(3) else { return nil }
        func tail(_ b: [UInt8]) -> Int { b.suffix(3).reduce(0) { $0 << 8 | Int($1) } }
        return tail(bytes) - tail(other.bytes)
    }

    /// True when only the last byte differs: another radio or port of the same product, more often than not.
    public func sharesBlock(with other: HardwareAddress) -> Bool {
        bytes.count == other.bytes.count && bytes.dropLast() == other.bytes.dropLast()
    }

    /// `Character.isHexDigit` alone also accepts fullwidth digits, which `UInt8(_:radix:)` can't read.
    private static func isHexDigit(_ c: Character) -> Bool { c.isASCII && c.isHexDigit }

    private static func hex(_ b: UInt8) -> String {
        let s = String(b, radix: 16)
        return s.count == 1 ? "0" + s : s
    }
}

extension HardwareAddress: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let text = try c.decode(String.self)
        guard let a = HardwareAddress(text) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a hardware address: \(text)")
        }
        self = a
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// What an address says on its own, for the "about this address" card.
public struct AddressDetails: Hashable, Sendable {
    public var address: HardwareAddress
    /// From the IEEE registry; nil when unknown or when the address is locally administered.
    public var maker: String?
    public var isLocallyAdministered: Bool
    public var isMulticast: Bool
    public var radioHint: String
}

public extension HardwareAddress {
    func details(using registry: OUIRegistry = .shared) -> AddressDetails {
        AddressDetails(address: self, maker: registry.maker(for: self), isLocallyAdministered: isLocallyAdministered,
                       isMulticast: isMulticast, radioHint: radioHint)
    }
}
