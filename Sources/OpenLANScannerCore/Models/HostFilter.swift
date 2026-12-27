import Foundation

/// Which rows the results table shows. The single source of truth for filtering, filter labels,
/// and "Clear All Filters", so every entry point behaves the same. Criteria combine with "and".
public struct HostFilter: Equatable, Sendable {
    public var searchText: String
    public var status: HostReachability?
    /// True for devices that answered the latest scan, false for those that did not.
    public var responded: Bool?
    public var favoritesOnly: Bool
    /// A manufacturer as displayed, or `VendorName.unknown` / `.privateAddress`.
    public var vendor: String?
    public var category: DeviceCategory?
    public var hasHostname: Bool?
    public var hasMAC: Bool?

    public init(
        searchText: String = "", status: HostReachability? = nil, responded: Bool? = nil, favoritesOnly: Bool = false,
        vendor: String? = nil, category: DeviceCategory? = nil, hasHostname: Bool? = nil, hasMAC: Bool? = nil
    ) {
        self.searchText = searchText
        self.status = status
        self.responded = responded
        self.favoritesOnly = favoritesOnly
        self.vendor = vendor
        self.category = category
        self.hasHostname = hasHostname
        self.hasMAC = hasMAC
    }

    /// No filtering at all. "Clear All Filters" always means exactly this.
    public static let showAll = HostFilter()

    public var trimmedQuery: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Results are listed by IPv4 address, so an IPv6 search can never match.
    public var searchesForIPv6: Bool { IPv6Literal.matches(trimmedQuery) }

    /// True when any criterion could hide a row.
    public var isActive: Bool { !criteria.isEmpty || !trimmedQuery.isEmpty }

    /// One active criterion, with the filter that remains once it is removed.
    public struct Criterion: Identifiable, Equatable, Sendable {
        public var id: String
        public var label: String
        public var remaining: HostFilter
    }

    /// Every active criterion except the search text, which the search field shows itself.
    public var criteria: [Criterion] {
        var result: [Criterion] = []
        func add(_ id: String, _ label: String?, _ clear: (inout HostFilter) -> Void) {
            guard let label else { return }
            var remaining = self
            clear(&remaining)
            result.append(Criterion(id: id, label: label, remaining: remaining))
        }
        add("status", status?.displayLabel) { $0.status = nil }
        add("responded", responded.map { $0 ? "Responded" : "No response" }) { $0.responded = nil }
        add("favorites", favoritesOnly ? "Favorites" : nil) { $0.favoritesOnly = false }
        add("vendor", vendor) { $0.vendor = nil }
        add("category", category?.label) { $0.category = nil }
        add("hostname", hasHostname.map { $0 ? "Has hostname" : "No hostname" }) { $0.hasHostname = nil }
        add("mac", hasMAC.map { $0 ? "Has MAC address" : "No MAC address" }) { $0.hasMAC = nil }
        return result
    }

    /// Full description for assistive technology, including the search text.
    public var accessibilityDescription: String {
        let labels = criteria.map(\.label)
        let base = labels.isEmpty ? "All devices" : labels.joined(separator: ", ")
        return trimmedQuery.isEmpty ? base : "\(base), matching “\(trimmedQuery)”"
    }

    /// Matching rows in address order.
    public func apply(to hosts: [HostRecord]) -> [HostRecord] {
        let query = trimmedQuery.lowercased()
        let macQuery = MACQuery(query)
        return hosts.filter { host in
            if let status, host.status != status { return false }
            if let responded, (host.response == .responded) != responded { return false }
            if favoritesOnly, !host.isFavorite { return false }
            if let hasHostname, host.hasHostname != hasHostname { return false }
            if let hasMAC, (host.macAddress != nil) != hasMAC { return false }
            if let vendor, host.vendorFilterLabel != vendor { return false }
            if let category, host.categoryAssessment.category != category { return false }
            return query.isEmpty || Self.matches(host, query: query, macQuery: macQuery)
        }
        .sorted { $0.ip < $1.ip }
    }

    private static func matches(_ host: HostRecord, query: String, macQuery: MACQuery?) -> Bool {
        if host.ip.dotted.contains(query) { return true }
        // The familiar vendor name and the registered one both match.
        let text = [host.displayName, host.customName, host.hostname, host.vendor, host.vendorLabel]
        if text.contains(where: { $0?.lowercased().contains(query) ?? false }) { return true }
        if host.services.contains(where: { $0.name.lowercased().contains(query) }) { return true }
        if let category = host.classification?.category, category.label.lowercased().contains(query) { return true }
        guard let macQuery, let mac = host.macAddress else { return false }
        return macQuery.matches(mac)
    }
}

/// Saved between launches, without the search text. A search is a question about one moment.
extension HostFilter: Codable {
    private enum CodingKeys: String, CodingKey {
        case status, responded, favoritesOnly, vendor, category, hasHostname, hasMAC
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            status: try values.decodeIfPresent(HostReachability.self, forKey: .status),
            responded: try values.decodeIfPresent(Bool.self, forKey: .responded),
            favoritesOnly: try values.decodeIfPresent(Bool.self, forKey: .favoritesOnly) ?? false,
            vendor: try values.decodeIfPresent(String.self, forKey: .vendor),
            category: try values.decodeIfPresent(DeviceCategory.self, forKey: .category),
            hasHostname: try values.decodeIfPresent(Bool.self, forKey: .hasHostname),
            hasMAC: try values.decodeIfPresent(Bool.self, forKey: .hasMAC)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(status, forKey: .status)
        try values.encodeIfPresent(responded, forKey: .responded)
        try values.encode(favoritesOnly, forKey: .favoritesOnly)
        try values.encodeIfPresent(vendor, forKey: .vendor)
        try values.encodeIfPresent(category, forKey: .category)
        try values.encodeIfPresent(hasHostname, forKey: .hasHostname)
        try values.encodeIfPresent(hasMAC, forKey: .hasMAC)
    }
}

public extension HostRecord {
    var hasHostname: Bool { HostNaming.cleaned(hostname) != nil }
    /// Vendor group for filtering. Devices without a MAC address count as unknown.
    var vendorFilterLabel: String { vendorLabel ?? VendorName.unknown }
}

/// The view shown when the app opens.
public enum StartupFilter: String, CaseIterable, Sendable, Identifiable {
    case lastUsed, all, online, responded, favorites

    public var id: Self { self }

    public var label: String {
        switch self {
        case .lastUsed: return "Last used filters"
        case .all: return "All devices"
        case .online: return "Online"
        case .responded: return "Responded"
        case .favorites: return "Favorites"
        }
    }

    public func filter(lastUsed: HostFilter) -> HostFilter {
        switch self {
        case .lastUsed: return lastUsed
        case .all: return .showAll
        case .online: return HostFilter(status: .online)
        case .responded: return HostFilter(responded: true)
        case .favorites: return HostFilter(favoritesOnly: true)
        }
    }
}

/// A search query that could plausibly be part of a MAC address.
///
/// Accepts compact hex (`02de00`), colon or hyphen octets (`02:de`, `2-de-0`), and Cisco
/// dotted groups (`02de.0011`). Anything containing other characters is not a MAC query:
/// "demo" must never be reduced to "de".
struct MACQuery: Equatable {
    private enum Form: Equatable {
        case compact(String)
        case octets(String)
        case dotted(String)
    }

    private let form: Form

    init?(_ rawQuery: String) {
        let query = rawQuery.lowercased()
        func isHex(_ text: Substring) -> Bool { text.allSatisfy { $0.isASCII && $0.isHexDigit } }

        if isHex(query[...]) {
            guard (2...12).contains(query.count) else { return nil }
            form = .compact(query)
            return
        }

        let unified = query.replacingOccurrences(of: "-", with: ":")
        if unified.contains(":"), !unified.contains(".") {
            let groups = unified.split(separator: ":", omittingEmptySubsequences: false)
            guard groups.count <= 7, groups.allSatisfy({ $0.count <= 2 && isHex($0) }),
                  groups.contains(where: { !$0.isEmpty }),
                  groups.dropFirst().dropLast().allSatisfy({ !$0.isEmpty })
            else { return nil }
            // `arp` drops leading zeros ("2:de:0:11"). Pad every octet the user has finished typing.
            let padded = groups.enumerated().map { index, group in
                index < groups.count - 1 && group.count == 1 ? "0\(group)" : String(group)
            }
            form = .octets(padded.joined(separator: ":"))
            return
        }

        if query.contains("."), !query.contains(":"), !query.contains("-") {
            // Finished groups need four digits, so IPv4 text such as "203.0" is excluded.
            let groups = query.split(separator: ".", omittingEmptySubsequences: false)
            guard (2...3).contains(groups.count), groups.allSatisfy({ $0.count <= 4 && isHex($0) }),
                  groups.dropLast().allSatisfy({ $0.count == 4 })
            else { return nil }
            form = .dotted(query)
            return
        }
        return nil
    }

    func matches(_ mac: String) -> Bool {
        let hex = Array(mac.lowercased().filter(\.isHexDigit))
        func grouped(_ size: Int, _ separator: String) -> String {
            stride(from: 0, to: hex.count, by: size)
                .map { String(hex[$0..<min($0 + size, hex.count)]) }
                .joined(separator: separator)
        }
        switch form {
        case .compact(let text): return String(hex).contains(text)
        case .octets(let text): return grouped(2, ":").contains(text)
        case .dotted(let text): return grouped(4, ".").contains(text)
        }
    }
}

/// How many devices each filter choice matches, over all results.
public struct ResultCounts: Equatable, Sendable {
    public struct Group<Value: Hashable & Sendable>: Equatable, Sendable, Identifiable {
        public var value: Value
        public var count: Int
        public var id: Value { value }
    }

    public private(set) var total = 0
    public private(set) var responded = 0
    public private(set) var favorites = 0
    public private(set) var withHostname = 0
    public private(set) var withMAC = 0
    private var statuses: [HostReachability: Int] = [:]
    /// Named manufacturers in alphabetical order, then private addresses and unknown vendors.
    public private(set) var vendors: [Group<String>] = []
    /// In the order of `DeviceCategory`.
    public private(set) var categories: [Group<DeviceCategory>] = []

    public init(_ hosts: [HostRecord] = []) {
        var vendorCounts: [String: Int] = [:]
        var categoryCounts: [DeviceCategory: Int] = [:]
        for host in hosts {
            total += 1
            statuses[host.status, default: 0] += 1
            if host.response == .responded { responded += 1 }
            if host.isFavorite { favorites += 1 }
            if host.hasHostname { withHostname += 1 }
            if host.macAddress != nil { withMAC += 1 }
            vendorCounts[host.vendorFilterLabel, default: 0] += 1
            categoryCounts[host.categoryAssessment.category, default: 0] += 1
        }
        let last = [VendorName.privateAddress, VendorName.unknown]
        vendors = vendorCounts.keys.filter { !last.contains($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .appending(last.filter { vendorCounts[$0] != nil })
            .map { Group(value: $0, count: vendorCounts[$0] ?? 0) }
        categories = DeviceCategory.allCases.compactMap { category in
            categoryCounts[category].map { Group(value: category, count: $0) }
        }
    }

    public func count(_ status: HostReachability) -> Int { statuses[status] ?? 0 }

    /// "24 devices • 18 online • 3 offline • 3 unknown". Statuses with no devices are left out.
    public var summary: String {
        guard total > 0 else { return "No devices" }
        let parts = [HostReachability.online, .offline, .unknown, .scanning].compactMap { status in
            count(status) > 0 ? "\(count(status).formatted()) \(status.displayLabel.lowercased())" : nil
        }
        return ([total == 1 ? "1 device" : "\(total.formatted()) devices"] + parts).joined(separator: " • ")
    }
}

private extension Array {
    func appending(_ other: [Element]) -> [Element] { self + other }
}
