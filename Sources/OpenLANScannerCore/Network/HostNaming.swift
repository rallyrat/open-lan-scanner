import Foundation

/// Shared helpers for cleaning and presenting LAN hostnames.
public enum HostNaming {
    /// Returns a usable hostname, or `nil` when the value is empty / just an IP.
    public static func cleaned(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        while value.hasSuffix(".") {
            value.removeLast()
        }
        if IPv4Address(string: value) != nil || IPv6Literal.matches(value) {
            return nil
        }
        return value
    }

    /// Short label for the Name column (drops a trailing `.local`).
    public static func friendlyDisplayName(_ hostname: String) -> String {
        guard let cleaned = cleaned(hostname) else { return hostname }
        if cleaned.lowercased().hasSuffix(".local") {
            let trimmed = String(cleaned.dropLast(6))
            return trimmed.isEmpty ? cleaned : trimmed
        }
        return cleaned
    }
}
