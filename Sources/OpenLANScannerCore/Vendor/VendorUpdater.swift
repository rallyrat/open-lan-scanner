import Foundation

/// One IEEE registry, and what a complete copy of it looks like.
public struct VendorRegistry: Sendable, Equatable {
    public var name: String
    public var url: URL
    public var prefixLength: Int
    public var minimumEntries: Int

    public static let all = [
        VendorRegistry(name: "MA-L", url: URL(string: "https://standards-oui.ieee.org/oui/oui.csv")!, prefixLength: 6, minimumEntries: 30_000),
        VendorRegistry(name: "MA-M", url: URL(string: "https://standards-oui.ieee.org/oui28/mam.csv")!, prefixLength: 7, minimumEntries: 4_000),
        VendorRegistry(name: "MA-S", url: URL(string: "https://standards-oui.ieee.org/oui36/oui36.csv")!, prefixLength: 9, minimumEntries: 5_000)
    ]

    public init(name: String, url: URL, prefixLength: Int, minimumEntries: Int) {
        self.name = name
        self.url = url
        self.prefixLength = prefixLength
        self.minimumEntries = minimumEntries
    }
}

public struct VendorDownload: Sendable {
    public var data: Data
    public var modified: Date?

    public init(data: Data, modified: Date? = nil) {
        self.data = data
        self.modified = modified
    }
}

public protocol VendorDownloading: Sendable {
    /// Fetches a public list. `progress` runs from 0 to 1.
    func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDownload
}

/// Downloads the public IEEE lists and builds a database from them. The requests carry nothing
/// about the user or the devices found: every copy of the app asks for the same three files.
public struct VendorUpdater: Sendable {
    private let downloader: any VendorDownloading
    private let registries: [VendorRegistry]

    public init(downloader: any VendorDownloading = HTTPSVendorDownloader(), registries: [VendorRegistry] = VendorRegistry.all) {
        self.downloader = downloader
        self.registries = registries
    }

    public func fetch(progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDatabase {
        var prefixes: [String: String] = [:]
        var newest: Date?
        for (index, registry) in registries.enumerated() {
            let share = 1 / Double(registries.count)
            let file = try await downloader.download(registry.url) { progress((Double(index) + $0) * share) }
            try Task.checkCancellation()
            guard let text = String(data: file.data, encoding: .utf8) else {
                throw VendorDatabaseError.unreadable("\(registry.name) is not text")
            }
            let parsed = VendorCSV.parse(text)
            guard parsed.isIEEE else { throw VendorDatabaseError.unreadable("\(registry.name) is not an IEEE list") }
            let entries = parsed.prefixes.filter { $0.key.utf8.count == registry.prefixLength }
            guard entries.count >= registry.minimumEntries, entries.count == parsed.prefixes.count else {
                throw VendorDatabaseError.incomplete("\(registry.name) has \(entries.count.formatted()) usable entries")
            }
            prefixes.merge(entries) { first, _ in first }
            if let modified = file.modified { newest = max(newest ?? modified, modified) }
        }
        let calendar = Calendar(identifier: .iso8601)
        let date = calendar.dateComponents(in: .gmt, from: newest ?? Date())
        return VendorDatabase(
            prefixes: prefixes,
            version: String(format: "%04d.%02d.%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0),
            source: "IEEE Registration Authority public listings (MA-L, MA-M, MA-S)"
        )
    }
}

/// Plain HTTPS downloads without cookies, caches, or credentials.
public struct HTTPSVendorDownloader: VendorDownloading {
    public init() {}

    public func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDownload {
        guard url.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(from: url, delegate: HTTPSOnlyRedirects())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        let expected = http.expectedContentLength
        guard expected <= VendorDatabase.maximumByteCount else { throw VendorDatabaseError.tooLarge }
        var data = Data()
        data.reserveCapacity(max(0, Int(expected)))
        for try await byte in bytes {
            data.append(byte)
            if data.count % 65_536 == 0 {
                guard data.count <= VendorDatabase.maximumByteCount else { throw VendorDatabaseError.tooLarge }
                if expected > 0 { progress(min(1, Double(data.count) / Double(expected))) }
            }
        }
        progress(1)
        return VendorDownload(data: data, modified: http.value(forHTTPHeaderField: "Last-Modified").flatMap(Self.httpDate))
    }

    private static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }
}

private final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        request.url?.scheme == "https" ? request : nil
    }
}
