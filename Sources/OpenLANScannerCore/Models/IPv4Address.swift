import Foundation

/// IPv4 address with numeric ordering suitable for table sorting.
public struct IPv4Address: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            // UInt32 alone would also accept a sign, as in "+1".
            guard (1...3).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let octet = UInt32(part), octet <= 255
            else { return nil }
            value = (value << 8) | octet
        }
        self.rawValue = value
    }

    private enum CodingKeys: String, CodingKey { case rawValue }

    /// Reads the stored form and, for hand-written favorites, a plain "203.0.113.7".
    public init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            guard let address = IPv4Address(string: text) else {
                throw IPv6Literal.matches(text)
                    ? AddressParseError.ipv6Unsupported(text) : AddressParseError.invalidAddress(text)
            }
            self = address
        } else {
            rawValue = try decoder.container(keyedBy: CodingKeys.self).decode(UInt32.self, forKey: .rawValue)
        }
    }

    public var description: String {
        let a = (rawValue >> 24) & 0xFF
        let b = (rawValue >> 16) & 0xFF
        let c = (rawValue >> 8) & 0xFF
        let d = rawValue & 0xFF
        return "\(a).\(b).\(c).\(d)"
    }

    public var dotted: String { description }

    public static func < (lhs: IPv4Address, rhs: IPv4Address) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public func advanced(by distance: Int) -> IPv4Address? {
        let next = Int64(rawValue) + Int64(distance)
        guard next >= 0, next <= Int64(UInt32.max) else { return nil }
        return IPv4Address(rawValue: UInt32(next))
    }
}
