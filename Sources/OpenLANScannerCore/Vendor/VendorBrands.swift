import Foundation
import os

/// A familiar brand and its logo. The official registered name stays on the device; this only
/// decides how the manufacturer looks.
public struct VendorBrand: Sendable, Identifiable, Equatable, Decodable {
    public let id: String
    public let name: String
    /// Brand color as six hex digits.
    public let color: String
    /// Extent of the artwork inside `path`: x, y, width, height.
    public let bounds: [Double]
    /// Outline as absolute "M x y", "L x y", "C x1 y1 x2 y2 x y", and "Z", with y pointing down.
    public let path: String
    public let registered: [String]

    public var aspectRatio: Double { bounds[2] / bounds[3] }
}

/// Maps registered manufacturer names to brands.
///
/// Only names on the reviewed list match, after ignoring capitals, punctuation, and legal endings.
/// Partial matches are never used: many registered companies share a word with a famous brand.
public final class VendorBrands: Sendable {
    /// Bundled brands, or an empty list where the resource is missing. Read once.
    public static let shared: VendorBrands = {
        guard let url = BundledResources.vendorLogosURL(), let brands = try? VendorBrands(contentsOf: url) else {
            return VendorBrands([])
        }
        return brands
    }()

    public let all: [VendorBrand]
    public let source: String
    private let byKey: [String: Int]
    /// Official name to brand index, or -1. Names repeat constantly while a table scrolls.
    private let cache = OSAllocatedUnfairLock<[String: Int]>(initialState: [:])

    private struct File: Decodable {
        var format: String
        var source: String
        var brands: [VendorBrand]
    }

    public init(_ brands: [VendorBrand], source: String = "") {
        // Damaged entries are dropped, so a logo either draws correctly or not at all.
        all = brands.filter { $0.bounds.count == 4 && $0.bounds[2] > 0 && $0.bounds[3] > 0 && !$0.path.isEmpty }
        self.source = source
        byKey = Dictionary(
            all.enumerated().flatMap { index, brand in brand.registered.map { (Self.key($0), index) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    public convenience init(contentsOf url: URL) throws {
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        guard file.format == "ols-logos-2" else { throw CocoaError(.fileReadCorruptFile) }
        self.init(file.brands, source: file.source)
    }

    public func brand(for official: String?) -> VendorBrand? {
        guard let official, !byKey.isEmpty else { return nil }
        let index = cache.withLock { cache in
            if let known = cache[official] { return known }
            let found = byKey[Self.key(official)] ?? -1
            cache[official] = found
            return found
        }
        return index < 0 ? nil : all[index]
    }

    private static let endings: Set<String> = [
        "inc", "incorporated", "ltd", "limited", "co", "corp", "corporation", "company", "llc", "gmbh",
        "ag", "sa", "bv", "nv", "ab", "oy", "plc", "srl", "pte", "pty"
    ]

    /// Comparison form of a registered name. Keep in step with `Scripts/update-vendor-logos.py`.
    static func key(_ name: String) -> String {
        var words = name.lowercased().replacingOccurrences(of: "'", with: "")
            .split { !($0.isLetter || $0.isNumber) }
        while words.count > 1, let last = words.last, endings.contains(String(last)) { words.removeLast() }
        return words.joined(separator: " ")
    }
}
