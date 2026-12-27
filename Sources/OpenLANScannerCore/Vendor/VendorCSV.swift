import Foundation

/// Reads IEEE registry CSV files (`Registry,Assignment,Organization Name,…`) and plain
/// `Assignment,Organization` lists.
public enum VendorCSV {
    public struct Result: Sendable {
        public var prefixes: [String: String] = [:]
        /// Rows whose prefix was already listed. The first entry wins.
        public var duplicates = 0
        public var isIEEE = false
    }

    /// IEEE holds these blocks only to divide them further, so they name no manufacturer.
    static let subdividedBlockOwner = "IEEE Registration Authority"

    public static func parse(_ text: String) -> Result {
        var result = Result()
        for (index, record) in records(text).enumerated() {
            if index == 0, record.contains(where: { $0.lowercased().contains("assignment") }) {
                result.isIEEE = record[0].lowercased().contains("registry")
                continue
            }
            let isIEEERow = result.isIEEE || (record.count >= 3 && record[0].uppercased().hasPrefix("MA-"))
            guard record.count >= (isIEEERow ? 3 : 2) else { continue }
            let prefix = record[isIEEERow ? 1 : 0].uppercased().filter { $0 != ":" && $0 != "-" }
            let name = record[isIEEERow ? 2 : 1].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: "#")) // Marks header lines in the database.
            guard VendorDatabase.prefixLengths.contains(prefix.utf8.count),
                  MACAddressParsing.hexValue(prefix.utf8) != nil,
                  !name.isEmpty, name != subdividedBlockOwner
            else { continue }
            if result.prefixes[prefix] == nil { result.prefixes[prefix] = name } else { result.duplicates += 1 }
        }
        return result
    }

    /// Splits CSV into records, allowing quoted fields that contain commas, quotes, or line breaks.
    private static func records(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field: [UInt8] = []
        var quoted = false
        let bytes = Array(text.utf8)
        var index = 0
        func endField() {
            record.append(String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespaces))
            field.removeAll(keepingCapacity: true)
        }
        func endRecord() {
            endField()
            if record != [""] { records.append(record) }
            record.removeAll(keepingCapacity: true)
        }
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "\"") where quoted && index + 1 < bytes.count && bytes[index + 1] == byte:
                field.append(byte)
                index += 1
            case UInt8(ascii: "\""): quoted.toggle()
            case UInt8(ascii: ",") where !quoted: endField()
            case 0x0A, 0x0D: if quoted { field.append(0x20) } else { endRecord() }
            default: field.append(byte)
            }
            index += 1
        }
        endRecord()
        return records
    }
}
