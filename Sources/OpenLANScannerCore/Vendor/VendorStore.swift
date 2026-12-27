import Foundation
import os

/// The vendor database files on disk, and the rules for replacing them safely.
///
/// The app reads the first of these that is valid: the downloaded database, the one it replaced,
/// then the copy inside the app.
public struct VendorStore: Sendable {
    public enum Origin: String, Sendable { case downloaded, previous, bundled, none }

    public struct Loaded: Sendable {
        public var database: VendorDatabase
        public var origin: Origin
        public var url: URL?
        /// A downloaded file existed but was damaged.
        public var recovered: Bool
    }

    public let directory: URL
    public let bundledURL: URL?

    public init(directory: URL, bundledURL: URL?) {
        self.directory = directory
        self.bundledURL = bundledURL
    }

    public static func standard() throws -> VendorStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return VendorStore(
            directory: base.appendingPathComponent("OpenLANScanner", isDirectory: true),
            bundledURL: BundledResources.vendorDatabaseURL()
        )
    }

    /// The copy inside the app and an unused temporary folder, for demos.
    public static func bundledOnly() -> VendorStore {
        VendorStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent("OpenLANScanner-\(UUID().uuidString)"),
            bundledURL: BundledResources.vendorDatabaseURL()
        )
    }

    public var databaseURL: URL { directory.appendingPathComponent("vendors.tsv") }
    public var previousURL: URL { directory.appendingPathComponent("vendors-previous.tsv") }
    /// Written by "Import OUI CSV" before 0.3.0. Never changed or removed.
    var legacyImportURL: URL { directory.appendingPathComponent("oui.csv") }

    public func load() -> Loaded {
        let files = FileManager.default
        if !files.fileExists(atPath: databaseURL.path), !files.fileExists(atPath: previousURL.path),
           files.fileExists(atPath: legacyImportURL.path), let upgraded = try? importCSV(from: legacyImportURL) {
            return upgraded
        }
        var damaged = false
        for (url, origin) in [(databaseURL, Origin.downloaded), (previousURL, .previous)]
        where files.fileExists(atPath: url.path) {
            if let database = try? VendorDatabase(contentsOf: url) {
                return Loaded(database: database, origin: origin, url: url, recovered: damaged)
            }
            damaged = true
        }
        var bundled = loadBundled()
        bundled.recovered = damaged
        return bundled
    }

    func loadBundled() -> Loaded {
        guard let bundledURL, let database = try? VendorDatabase(contentsOf: bundledURL) else {
            return Loaded(database: .empty, origin: .none, url: nil, recovered: false)
        }
        return Loaded(database: database, origin: .bundled, url: bundledURL, recovered: false)
    }

    /// Replaces the downloaded database in one step. The new file is read back before the switch,
    /// and the working one is kept as the fallback.
    @discardableResult
    public func install(_ database: VendorDatabase) throws -> Loaded {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent("vendors-\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staged) }
        try database.serialized().write(to: staged)
        let verified = try VendorDatabase(contentsOf: staged)

        if (try? VendorDatabase(contentsOf: databaseURL)) != nil {
            _ = try? files.removeItem(at: previousURL)
            try files.copyItem(at: databaseURL, to: previousURL)
        }
        // rename(2) swaps the file atomically: a crash leaves either the old file or the new one.
        guard rename(staged.path, databaseURL.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: databaseURL.path])
        }
        return Loaded(database: verified, origin: .downloaded, url: databaseURL, recovered: false)
    }

    /// Goes back to the copy inside the app. The legacy import is set aside so it is not applied again.
    public func restoreBundled() throws -> Loaded {
        let files = FileManager.default
        let bundled = loadBundled()
        guard bundled.origin == .bundled else { throw VendorDatabaseError.unreadable("this app has no bundled copy") }
        for url in [databaseURL, previousURL] where files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        if files.fileExists(atPath: legacyImportURL.path) {
            let aside = legacyImportURL.appendingPathExtension("imported")
            try? files.removeItem(at: aside)
            try files.moveItem(at: legacyImportURL, to: aside)
        }
        return bundled
    }

    /// Adds the entries of an IEEE or `Assignment,Organization` CSV to the bundled database. The
    /// file's own entries win.
    public func importCSV(from url: URL) throws -> Loaded {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= VendorDatabase.maximumByteCount else { throw VendorDatabaseError.tooLarge }
        let imported = VendorCSV.parse(try String(contentsOf: url, encoding: .utf8)).prefixes
        guard !imported.isEmpty else { throw VendorDatabaseError.unreadable("the file has no vendor prefixes") }
        let base = loadBundled().database
        return try install(VendorDatabase(
            prefixes: base.prefixes.merging(imported) { _, new in new },
            version: base.metadata.version.isEmpty ? "imported" : base.metadata.version,
            source: "\(url.lastPathComponent) added to the IEEE listings"
        ))
    }
}

/// The database in use, shared by scans and the interface so that an update applies to both.
public final class VendorDirectory: VendorLooking {
    private let current: OSAllocatedUnfairLock<VendorDatabase>

    public init(_ database: VendorDatabase = .empty) { current = OSAllocatedUnfairLock(initialState: database) }

    public var database: VendorDatabase {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    public func vendor(forMAC mac: String) -> String? { database.vendor(forMAC: mac) }
}
