import Foundation

public struct MACAddressInfo: Sendable, Equatable {
    /// 48-bit value.
    public var value: UInt64

    /// AABBCCDDEEFF
    public var hex: String { String(format: "%012llX", value) }

    /// AA:BB:CC:DD:EE:FF
    public var normalized: String {
        stride(from: 40, through: 0, by: -8)
            .map { String(format: "%02X", UInt8(truncatingIfNeeded: value >> UInt64($0))) }
            .joined(separator: ":")
    }

    /// Set by software instead of the manufacturer: private Wi-Fi addresses, virtual machines, and
    /// some network equipment. Its prefix says nothing about who made the device.
    public var isLocallyAdministered: Bool { value & 0x0200_0000_0000 != 0 }

    /// Names a group of devices, never one device. Includes broadcast.
    public var isMulticast: Bool { value & 0x0100_0000_0000 != 0 }

    /// True when the address can carry a manufacturer prefix.
    public var identifiesManufacturer: Bool { value != 0 && !isLocallyAdministered && !isMulticast }
}

public enum MACAddressParsing {
    /// Accepts `AA:BB:CC:DD:EE:FF`, `AA-BB-CC-DD-EE-FF`, `AABB.CCDD.EEFF`, and `AABBCCDDEEFF` in any
    /// case, and octets without a leading zero, as `arp` prints them. Anything else is not a MAC address.
    public static func parse(_ mac: String) -> MACAddressInfo? {
        let text = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        let colons = text.contains(":"), hyphens = text.contains("-"), dots = text.contains(".")
        let groups: [Substring]
        switch (colons, hyphens, dots) {
        case (true, false, false), (false, true, false):
            groups = text.split(separator: colons ? ":" : "-", omittingEmptySubsequences: false)
            guard groups.count == 6, groups.allSatisfy({ (1...2).contains($0.utf8.count) }) else { return nil }
        case (false, false, true):
            groups = text.split(separator: ".", omittingEmptySubsequences: false)
            guard groups.count == 3, groups.allSatisfy({ $0.utf8.count == 4 }) else { return nil }
        case (false, false, false):
            guard text.utf8.count == 12 else { return nil }
            groups = [text[...]]
        default:
            return nil
        }
        let bitsPerGroup = UInt64(48 / groups.count)
        var value: UInt64 = 0
        for group in groups {
            guard let part = hexValue(group.utf8) else { return nil }
            value = value << (bitsPerGroup % 48) | part
        }
        return MACAddressInfo(value: value)
    }

    /// ASCII hexadecimal only, unlike `Character.isHexDigit`, which also accepts full-width forms.
    static func hexValue(_ bytes: some Sequence<UInt8>) -> UInt64? {
        var value: UInt64 = 0
        for byte in bytes {
            switch byte {
            case 0x30...0x39: value = value << 4 | UInt64(byte - 0x30)
            case 0x41...0x46: value = value << 4 | UInt64(byte - 0x37)
            case 0x61...0x66: value = value << 4 | UInt64(byte - 0x57)
            default: return nil
            }
        }
        return value
    }
}
