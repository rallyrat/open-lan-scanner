import Foundation

/// Which rows the results table shows. The single source of truth for filtering, filter
/// labels, and the "show everything" action, so every entry point behaves the same.
public struct HostFilter: Equatable, Sendable {
    public var searchText: String
    public var respondedOnly: Bool
    public var favoritesOnly: Bool

    public init(searchText: String = "", respondedOnly: Bool = false, favoritesOnly: Bool = false) {
        self.searchText = searchText
        self.respondedOnly = respondedOnly
        self.favoritesOnly = favoritesOnly
    }

    /// No filtering at all. "Clear Filters" always means exactly this.
    public static let showAll = HostFilter()

    public var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Results are listed by IPv4 address, so an IPv6 search can never match.
    public var searchesForIPv6: Bool { IPv6Literal.matches(trimmedQuery) }

    /// True when any criterion could hide a row.
    public var isActive: Bool {
        respondedOnly || favoritesOnly || !trimmedQuery.isEmpty
    }

    /// Visible state of the filter control. Search text is shown by the search field itself.
    public var label: String {
        switch (respondedOnly, favoritesOnly) {
        case (false, false): return "All devices"
        case (true, false): return "Responded only"
        case (false, true): return "Favorites"
        case (true, true): return "Favorites that responded"
        }
    }

    /// Full description for assistive technology, including the search text.
    public var accessibilityDescription: String {
        trimmedQuery.isEmpty ? label : "\(label), matching “\(trimmedQuery)”"
    }

    public func apply(to hosts: [HostRecord]) -> [HostRecord] {
        let query = trimmedQuery.lowercased()
        let macQuery = MACQuery(query)
        return hosts.filter { host in
            if respondedOnly, host.status != .online { return false }
            if favoritesOnly, !host.isFavorite { return false }
            if query.isEmpty { return true }
            return Self.matches(host, query: query, macQuery: macQuery)
        }
        .sorted { $0.ip < $1.ip }
    }

    private static func matches(_ host: HostRecord, query: String, macQuery: MACQuery?) -> Bool {
        if host.ip.dotted.contains(query) { return true }
        let text = [host.displayName, host.customName, host.hostname, host.vendor]
        if text.contains(where: { $0?.lowercased().contains(query) ?? false }) { return true }
        if host.services.contains(where: { $0.name.lowercased().contains(query) }) { return true }
        guard let macQuery, let mac = host.macAddress else { return false }
        return macQuery.matches(mac)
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

/// Row counts for the results bar, keeping "visible" and "responded" separate.
public struct ResultCounts: Equatable, Sendable {
    public var total: Int
    public var visible: Int
    public var responded: Int

    public init(all: [HostRecord], visible: [HostRecord]) {
        total = all.count
        self.visible = visible.count
        responded = all.filter { $0.status == .online }.count
    }

    public var hidden: Int { total - visible }

    public var summary: String {
        guard total > 0 else { return "No results" }
        return "Showing \(visible) of \(total) · \(responded) responded"
    }
}
