import Darwin
import Foundation

/// Recognises IPv6 text so the app can say plainly that it scans IPv4 only.
///
/// Scanning an IPv6 subnet address by address is not possible: a /64 has 2^64 addresses.
public enum IPv6Literal {
    /// Accepts plain, bracketed (`[::1]`), and scoped (`fe80::1%en0`) addresses.
    public static func matches(_ text: String) -> Bool {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("["), value.hasSuffix("]") { value = String(value.dropFirst().dropLast()) }
        if let zone = value.firstIndex(of: "%") { value = String(value[..<zone]) }
        guard value.contains(":") else { return false }
        var address = in6_addr()
        return inet_pton(AF_INET6, value, &address) == 1
    }

    /// Also accepts a CIDR block or a range that starts or ends with an IPv6 address.
    static func matchesScanTarget(_ token: String) -> Bool {
        token.split(whereSeparator: { $0 == "/" || $0 == "-" }).contains { matches(String($0)) }
    }
}
