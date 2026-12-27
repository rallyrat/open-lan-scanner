import XCTest
@testable import OpenLANScannerCore

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let bundledDatabase = repository.appendingPathComponent("Resources/OUI/vendors.tsv")
private let bundledLogos = repository.appendingPathComponent("Resources/VendorLogos/logos.json")

final class VendorDatabaseTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ols-vendors-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var store: VendorStore { VendorStore(directory: folder, bundledURL: bundledDatabase) }

    func testEveryMACFormatFindsTheSameVendor() {
        let database = VendorDatabase(prefixes: ["001A2B": "Ayecom Technology Co., Ltd."])
        for mac in ["00:1A:2B:11:22:33", "00-1a-2b-11-22-33", "001A2B112233", "001A.2B11.2233"] {
            XCTAssertEqual(database.vendor(forMAC: mac), "Ayecom Technology Co., Ltd.", mac)
        }
        for bad in ["", "00:1A:2B", "00:1A:2B:11:22:ZZ", "00:1A:2B:11:22:33:44", "001A2B1122334", "hello"] {
            XCTAssertNil(MACAddressParsing.parse(bad), bad)
            XCTAssertNil(database.vendor(forMAC: bad), bad)
        }
    }

    func testLongestPrefixWins() {
        let database = VendorDatabase(prefixes: ["8C1F64": "Large", "8C1F640": "Medium", "8C1F640AB": "Small"])
        XCTAssertEqual(database.vendor(forMAC: "8C:1F:64:0A:BF:FF"), "Small")
        XCTAssertEqual(database.matchedPrefix(forMAC: "8C:1F:64:0A:BF:FF"), "8C:1F:64:0A:B")
        XCTAssertEqual(database.vendor(forMAC: "8C:1F:64:0F:00:00"), "Medium")
        XCTAssertEqual(database.vendor(forMAC: "8C:1F:64:F0:00:00"), "Large")
        XCTAssertEqual(database.matchedPrefix(forMAC: "8C:1F:64:F0:00:00"), "8C:1F:64")
        XCTAssertNil(database.matchedPrefix(forMAC: "8C:1F:65:F0:00:00"))
    }

    func testPrivateAndMulticastAddressesHaveNoVendor() {
        // Even a database that wrongly lists such a prefix must not name a manufacturer.
        let database = VendorDatabase(prefixes: ["020000": "Wrong", "010000": "Wrong"])
        XCTAssertNil(database.vendor(forMAC: "02:00:00:00:00:01"))
        XCTAssertNil(database.vendor(forMAC: "01:00:00:00:00:01"))
        XCTAssertEqual(VendorName.label(vendor: nil, macAddress: "02:00:00:00:00:01"), VendorName.privateAddress)
        XCTAssertEqual(VendorName.label(vendor: nil, macAddress: "00:00:01:00:00:01"), VendorName.unknown)
        XCTAssertNil(VendorName.label(vendor: nil, macAddress: nil))
    }

    func testDisplayNamesDropLegalEndingsOnly() {
        XCTAssertEqual(VendorName.display("Apple, Inc."), "Apple")
        XCTAssertEqual(VendorName.display("TP-LINK TECHNOLOGIES CO.,LTD."), "TP-LINK TECHNOLOGIES")
        XCTAssertEqual(VendorName.display("Co., Ltd."), "Co")
        XCTAssertEqual(VendorName.display("Private"), VendorName.unlisted)
    }

    func testBundledDatabaseIsCompleteAndFast() throws {
        let start = Date()
        let database = try VendorDatabase(contentsOf: bundledDatabase)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "loading")
        XCTAssertGreaterThan(database.metadata.entryCount, 50_000)
        for length in [6, 7, 9] { XCTAssertGreaterThan(database.entryCount(prefixLength: length), 5_000) }
        XCTAssertEqual(database.vendor(forMAC: "28:CD:C1:00:00:12"), "Raspberry Pi Trading Ltd")

        let lookups = Date()
        for value in 0..<100_000 { _ = database.vendor(forMAC: String(format: "%012X", value &* 2_654_435_761)) }
        XCTAssertLessThan(Date().timeIntervalSince(lookups), 5, "100,000 lookups")
    }

    func testDamagedFilesAreRefused() throws {
        let good = VendorDatabase(prefixes: ["001A2B": "A", "001A2C": "B"], version: "1", source: "s").serialized()
        XCTAssertEqual(try VendorDatabase(data: good).metadata.entryCount, 2)
        XCTAssertThrowsError(try VendorDatabase(data: good.dropLast(12)), "truncated")
        XCTAssertThrowsError(try VendorDatabase(data: Data("<html>".utf8)))
        XCTAssertThrowsError(try VendorDatabase(data: Data()))
    }

    func testInstallFallsBackThroughPreviousToBundled() throws {
        XCTAssertEqual(store.load().origin, .bundled)
        try store.install(VendorDatabase(prefixes: ["001A2B": "First"], version: "1", source: "test"))
        try store.install(VendorDatabase(prefixes: ["001A2B": "Second"], version: "2", source: "test"))
        XCTAssertEqual(store.load().database.metadata.version, "2")

        try Data("damaged".utf8).write(to: store.databaseURL)
        let recovered = store.load()
        XCTAssertEqual(recovered.database.metadata.version, "1")
        XCTAssertEqual(recovered.origin, .previous)
        XCTAssertTrue(recovered.recovered)

        // A damaged current file must not overwrite the good previous one.
        try store.install(VendorDatabase(prefixes: ["001A2B": "Third"], version: "3", source: "test"))
        XCTAssertEqual(try VendorDatabase(contentsOf: store.previousURL).metadata.version, "1")

        try Data("damaged".utf8).write(to: store.databaseURL)
        try Data("damaged".utf8).write(to: store.previousURL)
        XCTAssertEqual(store.load().origin, .bundled)
        XCTAssertEqual(try store.restoreBundled().origin, .bundled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.databaseURL.path))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".tmp") })
    }

    func testImportAddsToTheBundledListAndRejectsNonsense() throws {
        let csv = folder.appendingPathComponent("mine.csv")
        try "Assignment,Organization\n001A2B,\"Mine, Ltd.\"\nF0D1A9ABC,Long\n".write(to: csv, atomically: true, encoding: .utf8)
        let loaded = try store.importCSV(from: csv)
        XCTAssertEqual(loaded.database.vendor(forMAC: "001A2B000000"), "Mine, Ltd.")
        XCTAssertGreaterThan(loaded.database.metadata.entryCount, 50_000)

        try "not,enough\n".write(to: csv, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.importCSV(from: csv))
        XCTAssertEqual(store.load().database.vendor(forMAC: "001A2B000000"), "Mine, Ltd.", "the working one is kept")
    }

    func testImportFromAnEarlierVersionIsCarriedOverAndKept() throws {
        try "Assignment,Organization\n001A2B,Mine\n".write(to: store.legacyImportURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(store.load().database.vendor(forMAC: "001A2B000000"), "Mine")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.legacyImportURL.path))
        _ = try store.restoreBundled()
        XCTAssertNotEqual(store.load().database.vendor(forMAC: "001A2B000000"), "Mine")
    }

    // MARK: Updating

    private struct Downloads: VendorDownloading {
        var files: [String: String]
        func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDownload {
            guard let text = files[url.lastPathComponent] else { throw URLError(.notConnectedToInternet) }
            progress(1)
            return VendorDownload(data: Data(text.utf8), modified: Date(timeIntervalSince1970: 1_798_000_000))
        }
    }

    private let registries = [
        VendorRegistry(name: "MA-L", url: URL(string: "https://example.org/l.csv")!, prefixLength: 6, minimumEntries: 2),
        VendorRegistry(name: "MA-S", url: URL(string: "https://example.org/s.csv")!, prefixLength: 9, minimumEntries: 1)
    ]
    private let header = "Registry,Assignment,Organization Name,Organization Address\n"

    private func update(_ files: [String: String]) async throws -> VendorDatabase {
        try await VendorUpdater(downloader: Downloads(files: files), registries: registries).fetch { _ in }
    }

    func testUpdateCombinesListsAndSurvivesDuplicates() async throws {
        let large = header + "MA-L,001A2B,\"A, Inc.\",x\nMA-L,001A2C,B,x\nMA-L,001A2B,\"A, Inc.\",x\n"
        let database = try await update(["l.csv": large, "s.csv": header + "MA-S,8C1F640AB,C,x\n"])
        XCTAssertEqual(database.metadata.entryCount, 3)
        XCTAssertEqual(database.vendor(forMAC: "8C1F640AB000"), "C")
        XCTAssertEqual(database.metadata.version, "2026.12.23")
    }

    func testBadUpdatesAreRefused() async {
        let small = header + "MA-S,8C1F640AB,C,x\n"
        let cases: [(String, [String: String])] = [
            ("offline", [:]),
            ("second file missing", ["l.csv": header + "MA-L,001A2B,A,x\nMA-L,001A2C,B,x\n"]),
            ("too few entries", ["l.csv": header + "MA-L,001A2B,A,x\n", "s.csv": small]),
            ("wrong list", ["l.csv": small, "s.csv": small]),
            ("a web page", ["l.csv": "<html>Sign in</html>", "s.csv": small])
        ]
        for (name, files) in cases {
            do {
                _ = try await update(files)
                XCTFail(name)
            } catch {}
        }
    }

    func testRealListsAreHTTPSOnly() async {
        XCTAssertTrue(VendorRegistry.all.allSatisfy { $0.url.scheme == "https" && $0.url.host == "standards-oui.ieee.org" && $0.url.query == nil })
        do {
            _ = try await HTTPSVendorDownloader().download(URL(string: "http://example.org/")!) { _ in }
            XCTFail("plain HTTP must be refused before any request")
        } catch {}
    }
}

final class VendorBrandTests: XCTestCase {
    private var brands = VendorBrands([])

    override func setUpWithError() throws { brands = try VendorBrands(contentsOf: bundledLogos) }

    func testSpellingsOfOneCompanyShareALogo() {
        for name in ["Apple, Inc.", "Apple Inc", "APPLE", "Apple Computer, Inc.", "apple inc."] {
            XCTAssertEqual(brands.brand(for: name)?.id, "apple", name)
        }
        XCTAssertEqual(brands.brand(for: "Cisco Meraki")?.id, "cisco")
        XCTAssertEqual(brands.brand(for: "TP-LINK TECHNOLOGIES CO.,LTD.")?.name, "TP-Link")
        XCTAssertEqual(brands.brand(for: "Routerboard.com")?.id, "mikrotik")
    }

    func testCompaniesThatOnlyShareAWordGetNoLogo() {
        for name in ["Pico-Tesla Magnetic Therapies", "Tesla Controls", "HP Tuners LLC", "RING ACCESS, INC.", "Peloton Technology",
                     "Meta-Networks, LLC", "SENTRY Co., LTD.", "Hitachi-LG Data Storage Korea, Inc", "Applebee", "Apple Valley, Inc.",
                     "AVM ELECTRONICS PTE LTD", "Eve Systems GmbH", "SHARP Corporation", "", "Private"] {
            XCTAssertNil(brands.brand(for: name), name)
        }
        XCTAssertNil(brands.brand(for: nil))
    }

    func testBrandsWithoutPermittedArtworkStayWithoutALogo() {
        for name in ["Microsoft Corporation", "Amazon Technologies Inc.", "D-Link International", "REALTEK SEMICONDUCTOR CORP."] {
            XCTAssertNil(brands.brand(for: name), name)
        }
    }

    func testRegistryIsConsistent() throws {
        XCTAssertGreaterThan(brands.all.count, 100)
        XCTAssertEqual(Set(brands.all.map(\.id)).count, brands.all.count)
        for brand in brands.all {
            XCTAssertNotNil(UInt32(brand.color, radix: 16), brand.id)
            for name in brand.registered { XCTAssertEqual(brands.brand(for: name)?.id, brand.id, name) }
        }
    }

    func testDamagedLogoIsDropped() {
        let broken = VendorBrand(id: "x", name: "X", color: "000000", bounds: [0, 0, 0, 5], path: "M0 0", registered: ["X"])
        XCTAssertNil(VendorBrands([broken]).brand(for: "X"))
        XCTAssertThrowsError(try VendorBrands(contentsOf: bundledDatabase))
    }
}

final class DeviceCategoryTests: XCTestCase {
    private func assess(_ name: String?, mac: String? = nil, vendor: String? = nil, bonjour: String? = nil) -> DeviceCategory {
        HostRecord(
            ip: IPv4Address(string: "203.0.113.1")!, status: .online, hostname: name, macAddress: mac, vendor: vendor,
            evidence: bonjour.map { [DiscoveryEvidence(kind: .bonjour, detail: $0)] } ?? []
        ).categoryAssessment.category
    }

    func testManufacturerAloneNeverDecides() {
        for vendor in ["Apple, Inc.", "Raspberry Pi Trading Ltd", "Synology Incorporated", "HP Inc.", "VMware, Inc."] {
            XCTAssertEqual(assess(nil, mac: "00:03:93:00:00:01", vendor: vendor), .unknown, vendor)
        }
    }

    func testEvidenceFromTheDevice() {
        XCTAssertEqual(assess("Annas-iPhone.local"), .smartphone)
        XCTAssertEqual(assess("MacBook-Pro-2.local"), .laptop)
        XCTAssertEqual(assess("mac-mini.lan"), .mac)
        XCTAssertEqual(assess("apple-tv.lan"), .tv)
        XCTAssertEqual(assess("iPhone15"), .smartphone)
        XCTAssertEqual(assess("raspberrypi"), .raspberryPi)
        XCTAssertEqual(assess("office", bonjour: "_ipp._tcp"), .printer)
        XCTAssertEqual(assess(nil, mac: "00:0C:29:00:00:01"), .virtualMachine)
    }

    func testPartsOfWordsAndNetworkNamesDoNotCount() {
        for name in ["cameron", "nasa", "capricorn", "host.printer.example", "machine", "10.0.0.1"] {
            XCTAssertEqual(assess(name), .unknown, name)
        }
    }
}
