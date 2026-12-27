import Foundation

public protocol VendorLooking: Sendable {
    /// The registered manufacturer, or nil when the address does not identify one.
    func vendor(forMAC mac: String) -> String?
}

public enum VendorDatabaseError: LocalizedError, Equatable {
    case unreadable(String)
    case incomplete(String)
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail): return "The vendor database could not be read: \(detail)."
        case .incomplete(let detail): return "The vendor list looks incomplete: \(detail)."
        case .tooLarge: return "The vendor file is too large."
        }
    }
}

/// Manufacturer names by MAC address prefix.
///
/// Prefixes are kept as sorted integers that share one array of names, so 50,000 prefixes take
/// about a megabyte and a lookup is a few binary searches.
public struct VendorDatabase: VendorLooking, Sendable {
    public struct Metadata: Equatable, Sendable {
        /// Publication date of the source lists, such as "2026.12.28".
        public var version: String
        public var source: String
        public var entryCount: Int

        public init(version: String, source: String, entryCount: Int) {
            self.version = version
            self.source = source
            self.entryCount = entryCount
        }
    }

    /// Registered prefix lengths in hex digits, longest first: MA-S, MA-M, MA-L.
    static let prefixLengths = [9, 7, 6]
    static let formatName = "ols-vendors-1"
    public static let maximumByteCount = 32 * 1024 * 1024

    public let metadata: Metadata
    private let names: [String]
    /// Prefix value shifted left four bits, plus its length, so all lengths share one sorted array.
    private let keys: [UInt64]
    private let nameIndexes: [UInt32]

    public static let empty = VendorDatabase(prefixes: [:])

    public init(prefixes: [String: String], version: String = "", source: String = "") {
        var names: [String] = []
        var indexByName: [String: UInt32] = [:]
        var entries: [(UInt64, UInt32)] = []
        for (prefix, name) in prefixes {
            guard let key = Self.key(prefix) else { continue }
            let index = indexByName[name] ?? UInt32(names.count)
            if index == names.count {
                names.append(name)
                indexByName[name] = index
            }
            entries.append((key, index))
        }
        self.init(names: names, entries: entries, version: version, source: source)
    }

    private init(names: [String], entries: [(UInt64, UInt32)], version: String, source: String) {
        let sorted = entries.sorted { $0.0 < $1.0 }
        self.names = names
        keys = sorted.map(\.0)
        nameIndexes = sorted.map(\.1)
        metadata = Metadata(version: version, source: source, entryCount: sorted.count)
    }

    /// Reads the `ols-vendors-1` format written by `serialized()` and `Scripts/update-vendor-database.py`.
    /// Every line is checked: a damaged file is rejected instead of being partly used.
    public init(data: Data) throws {
        guard data.count <= Self.maximumByteCount else { throw VendorDatabaseError.tooLarge }
        var header: [String: String] = [:]
        var names: [String] = []
        var entries: [(UInt64, UInt32)] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            if line.first == UInt8(ascii: "#") {
                let parts = String(decoding: line.dropFirst(), as: UTF8.self).components(separatedBy: ": ")
                if parts.count >= 2 { header[parts[0]] = parts.dropFirst().joined(separator: ": ") }
                continue
            }
            guard let tab = line.lastIndex(of: UInt8(ascii: "\t")), tab > line.startIndex,
                  let name = String(bytes: line[..<tab], encoding: .utf8)
            else { throw VendorDatabaseError.unreadable("a line is damaged") }
            let index = UInt32(names.count)
            names.append(name)
            for prefix in line[(tab + 1)...].split(separator: UInt8(ascii: " ")) {
                guard Self.prefixLengths.contains(prefix.count), let value = MACAddressParsing.hexValue(prefix)
                else { throw VendorDatabaseError.unreadable("a prefix is damaged") }
                entries.append((value << 4 | UInt64(prefix.count), index))
            }
        }
        guard header["format"] == Self.formatName else { throw VendorDatabaseError.unreadable("unknown format") }
        self.init(names: names, entries: entries, version: header["version"] ?? "", source: header["source"] ?? "")
        // A truncated file has fewer prefixes than its header promises.
        guard let expected = header["entries"].flatMap(Int.init), expected == keys.count, expected > 0 else {
            throw VendorDatabaseError.unreadable("the entry count does not match")
        }
        guard zip(keys, keys.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw VendorDatabaseError.unreadable("a prefix is listed twice")
        }
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public func serialized() -> Data {
        var prefixes = [[String]](repeating: [], count: names.count)
        for (key, name) in zip(keys, nameIndexes) { prefixes[Int(name)].append(Self.prefix(key)) }
        let lines = zip(names, prefixes).filter { !$0.1.isEmpty }.sorted { $0.0 < $1.0 }
            .map { "\($0.0)\t\($0.1.sorted().joined(separator: " "))" }
        let header = ["#format: \(Self.formatName)", "#version: \(metadata.version)",
                      "#source: \(metadata.source)", "#entries: \(keys.count)"]
        return Data(((header + lines).joined(separator: "\n") + "\n").utf8)
    }

    /// Prefix to official name. For merging and tests; lookups never build this.
    public var prefixes: [String: String] {
        Dictionary(uniqueKeysWithValues: zip(keys, nameIndexes).map { (Self.prefix($0), names[Int($1)]) })
    }

    public func entryCount(prefixLength: Int) -> Int { keys.reduce(0) { $0 + (Int($1 & 0xF) == prefixLength ? 1 : 0) } }

    public func vendor(forMAC mac: String) -> String? {
        guard let info = MACAddressParsing.parse(mac), info.identifiesManufacturer else { return nil }
        for length in Self.prefixLengths {
            if let index = search(((info.value >> UInt64(48 - length * 4)) << 4) | UInt64(length)) {
                return names[Int(nameIndexes[index])]
            }
        }
        return nil
    }

    /// The registered prefix that decides the manufacturer, such as "8C:1F:64:0A:B".
    public func matchedPrefix(forMAC mac: String) -> String? {
        guard let info = MACAddressParsing.parse(mac), info.identifiesManufacturer else { return nil }
        for length in Self.prefixLengths where search(((info.value >> UInt64(48 - length * 4)) << 4) | UInt64(length)) != nil {
            return stride(from: 0, to: length, by: 2)
                .map { String(info.hex.dropFirst($0).prefix(min(2, length - $0))) }.joined(separator: ":")
        }
        return nil
    }

    private func search(_ key: UInt64) -> Int? {
        var low = 0, high = keys.count
        while low < high {
            let middle = (low + high) / 2
            if keys[middle] < key { low = middle + 1 } else { high = middle }
        }
        return low < keys.count && keys[low] == key ? low : nil
    }

    private static func key(_ prefix: String) -> UInt64? {
        guard prefixLengths.contains(prefix.utf8.count), let value = MACAddressParsing.hexValue(prefix.utf8) else { return nil }
        return value << 4 | UInt64(prefix.utf8.count)
    }

    private static func prefix(_ key: UInt64) -> String {
        String(format: "%0\(Int(key & 0xF))llX", key >> 4)
    }
}

/// How a device's manufacturer reads in the interface. Exports keep the official name.
public enum VendorName {
    public static let unknown = "Unknown vendor"
    public static let privateAddress = "Private address"
    public static let unlisted = "Unlisted"

    /// The label for a device, or nil when it has no MAC address to judge by.
    public static func label(vendor: String?, macAddress: String?) -> String? {
        if let vendor, !vendor.isEmpty { return VendorBrands.shared.brand(for: vendor)?.name ?? display(vendor) }
        guard let mac = macAddress.flatMap(MACAddressParsing.parse) else { return nil }
        return mac.isLocallyAdministered && !mac.isMulticast ? privateAddress : unknown
    }

    /// Longer explanation for tooltips and the inspector.
    public static func explanation(vendor: String?, macAddress: String?) -> String? {
        if vendor == "Private" { return "The manufacturer asked IEEE not to publish its name." }
        if let vendor, !vendor.isEmpty { return vendor }
        guard let mac = macAddress.flatMap(MACAddressParsing.parse) else { return nil }
        return mac.isLocallyAdministered
            ? "This address was set by software, often to protect privacy, so it does not identify the manufacturer."
            : "No manufacturer is registered for this address in the vendor database."
    }

    private static let legalForms: Set<String> = [
        "inc", "incorporated", "corp", "corporation", "co", "company", "ltd", "limited", "llc", "gmbh",
        "ag", "bv", "ab", "oy", "sa", "spa", "srl", "sas", "kg", "plc", "pte", "pty", "kk"
    ]

    /// Drops trailing legal forms: "Cisco Systems, Inc" becomes "Cisco Systems".
    public static func display(_ official: String) -> String {
        if official == "Private" { return unlisted }
        // "CO.,LTD" has no space, so commas also separate words.
        var words = official.replacingOccurrences(of: ",", with: ", ").split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last {
            let bare = last.lowercased().filter { $0.isLetter }
            guard bare.isEmpty || legalForms.contains(bare) else { break }
            words.removeLast()
        }
        let result = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",. &"))
        return result.isEmpty ? official : result
    }
}
