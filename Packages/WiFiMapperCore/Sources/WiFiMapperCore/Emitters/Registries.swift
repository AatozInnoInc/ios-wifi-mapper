import Foundation

/// Maker names for hardware-address prefixes, from the IEEE MA-L registry bundled as `oui.tsv`
/// (regenerate with `scripts/update-registries.sh`).
public struct OUIRegistry: Sendable {
    private let names: [UInt32: String]

    /// One `AABBCC<TAB>Organization` per line; other lines are skipped.
    public init(tsv: String) {
        var names: [UInt32: String] = [:]
        for line in tsv.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let key = line[..<tab]
            let name = line[line.index(after: tab)...].trimmingCharacters(in: .whitespaces)
            guard key.count == 6, let k = UInt32(key, radix: 16), !name.isEmpty else { continue }
            names[k] = name
        }
        self.names = names
    }

    public static let shared = OUIRegistry(tsv: RegistryResource.text("oui"))

    public var count: Int { names.count }

    /// Nil for unknown prefixes and for locally administered addresses, whose prefix names no maker.
    public func maker(for address: HardwareAddress) -> String? {
        guard !address.isLocallyAdministered else { return nil }
        let b = address.bytes
        return names[UInt32(b[0]) << 16 | UInt32(b[1]) << 8 | UInt32(b[2])]
    }
}

/// Company names for Bluetooth manufacturer IDs (the first two bytes of a BLE advertisement's
/// manufacturer data), from the Bluetooth SIG list bundled as `bluetooth-companies.tsv`.
public struct BluetoothCompanyRegistry: Sendable {
    private let names: [UInt16: String]

    /// One `000D<TAB>Name` per line; other lines are skipped.
    public init(tsv: String) {
        var names: [UInt16: String] = [:]
        for line in tsv.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let key = line[..<tab]
            let name = line[line.index(after: tab)...].trimmingCharacters(in: .whitespaces)
            guard key.count == 4, let k = UInt16(key, radix: 16), !name.isEmpty else { continue }
            names[k] = name
        }
        self.names = names
    }

    public static let shared = BluetoothCompanyRegistry(tsv: RegistryResource.text("bluetooth-companies"))

    public var count: Int { names.count }

    public func name(for companyID: UInt16) -> String? { names[companyID] }
}

enum RegistryResource {
    static func text(_ name: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }
}

/// Compares maker names from different registries: "Texas Instruments" (IEEE) and
/// "Texas Instruments Inc." (Bluetooth SIG) are the same company.
enum MakerName {
    private static let ignored: Set<String> = [
        "inc", "incorporated", "co", "corp", "corporation", "corporate", "company", "ltd", "limited", "llc",
        "gmbh", "ag", "sa", "bv", "oy", "ab", "plc", "pty", "srl", "spa", "kk", "the",
    ]

    static func tokens(_ name: String) -> [String] {
        name.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !ignored.contains($0) }
    }

    /// Same tokens once legal suffixes are dropped, or one name continues the other ("Sony" and
    /// "Sony Interactive"). "Private" registrations hide the maker, so they never match.
    static func same(_ a: String, _ b: String) -> Bool {
        let ta = tokens(a), tb = tokens(b)
        guard !ta.isEmpty, !tb.isEmpty, ta != ["private"], tb != ["private"] else { return false }
        let (short, long) = ta.count <= tb.count ? (ta, tb) : (tb, ta)
        return Array(long.prefix(short.count)) == short
    }
}
