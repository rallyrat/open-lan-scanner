import AppKit
import XCTest
@testable import OpenLANScanner
@testable import OpenLANScannerCore

@MainActor
final class LogoTests: XCTestCase {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    private let size = NSSize(width: 26, height: 16)

    private func brands() throws -> [VendorBrand] {
        try VendorBrands(contentsOf: Self.resources.appendingPathComponent("VendorLogos/logos.json")).all
    }

    /// Share of pixels with ink, and the bitmap, at a given scale and appearance.
    private func render(_ image: NSImage, scale: Int, dark: Bool) throws -> (ink: Double, bitmap: NSBitmapImageRep) {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(ceil(image.size.width)) * scale, pixelsHigh: Int(ceil(image.size.height)) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
        }
        NSGraphicsContext.restoreGraphicsState()
        var ink = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { ink += 1 }
        }
        return (Double(ink) / Double(bitmap.pixelsHigh * bitmap.pixelsWide), bitmap)
    }

    func testEveryLogoDrawsInProportionAtEveryScale() throws {
        for brand in try brands() {
            let image = try XCTUnwrap(VendorLogoImages.image(for: brand, fitting: size, appearance: IconAppearance()), brand.id)
            XCTAssertLessThanOrEqual(image.size.width, size.width + 0.01, brand.id)
            XCTAssertLessThanOrEqual(image.size.height, size.height + 0.01, brand.id)
            XCTAssertEqual(image.size.width / image.size.height, brand.aspectRatio, accuracy: 0.01, brand.id)
            for scale in [1, 2] {
                for dark in [false, true] {
                    XCTAssertGreaterThan(try render(image, scale: scale, dark: dark).ink, 0.08, "\(brand.id) \(scale)x dark=\(dark)")
                }
            }
        }
    }

    func testBlackLogoTurnsLightInDarkModeOnlyWhenAdapting() throws {
        let apple = try XCTUnwrap(try brands().first { $0.id == "apple" })
        func brightness(_ appearance: IconAppearance, dark: Bool) throws -> CGFloat {
            let image = try XCTUnwrap(VendorLogoImages.image(for: apple, fitting: NSSize(width: 64, height: 64), appearance: appearance))
            let bitmap = try render(image, scale: 1, dark: dark).bitmap
            return try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh * 6 / 10)?.usingColorSpace(.sRGB)).brightnessComponent
        }
        XCTAssertLessThan(try brightness(IconAppearance(), dark: false), 0.2)
        XCTAssertGreaterThan(try brightness(IconAppearance(), dark: true), 0.8)
        XCTAssertLessThan(try brightness(IconAppearance(adaptsToAppearance: false), dark: true), 0.2)
        let plain = VendorLogoImages.image(for: apple, fitting: size, appearance: IconAppearance(monochrome: true))
        XCTAssertEqual(plain?.isTemplate, true)
    }

    func testImagesAreBuiltOnceAndQuickToReuse() throws {
        let all = try brands()
        let first = VendorLogoImages.image(for: all[0], fitting: size, appearance: IconAppearance())
        XCTAssertTrue(first === VendorLogoImages.image(for: all[0], fitting: size, appearance: IconAppearance()))
        let start = Date()
        for index in 0..<100_000 { _ = VendorLogoImages.image(for: all[index % all.count], fitting: size, appearance: IconAppearance()) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testUndrawableArtworkAndMissingLogosFallBackToASymbol() throws {
        let broken = VendorBrand(id: "broken", name: "Broken", color: "zzz", bounds: [0, 0, 1, 1], path: "?", registered: [])
        XCTAssertNil(VendorLogoImages.image(for: broken, fitting: size, appearance: IconAppearance()))
        XCTAssertNotNil(VendorMark.logo(broken).image(fitting: size, appearance: IconAppearance()))
        XCTAssertEqual(VendorMark(vendor: "Nobody Knows, Inc.", macAddress: "00:00:01:00:00:01"), .generic)
        XCTAssertEqual(VendorMark(vendor: nil, macAddress: "02:00:00:00:00:01"), .privateAddress)
        XCTAssertEqual(VendorMark(vendor: nil, macAddress: "00:00:01:00:00:01"), .unknown)
        XCTAssertNil(VendorMark(vendor: nil, macAddress: nil))
    }

    func testEverySymbolExists() {
        let names = DeviceCategory.allCases.map(\.symbol) + [HostReachability.online, .offline, .unknown, .scanning].map(OLSTheme.statusSymbol)
            + [VendorMark.generic, .privateAddress, .unknown].map(\.symbol)
        for name in names { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }
    }

    func testSortingThousandsOfRowsIsQuick() {
        let rows = (0..<4_000).map { index in
            HostRecord(ip: IPv4Address(rawValue: 0x0A00_0000 + UInt32(index)), status: .online, vendor: "Vendor \(index % 50), Inc.")
        }
        let start = Date()
        _ = ResultsTableView.sorted(rows, column: .vendor, ascending: true)
        _ = ResultCounts(rows)
        _ = HostFilter(searchText: "vendor 7", status: .online).apply(to: rows)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }
}

@MainActor
final class UpdateControllerTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults.standard

    override func setUp() async throws {
        suite = "ols-updates-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testBuildWithoutFeedNeverChecks() {
        let updates = UpdateController(defaults: defaults)
        XCTAssertFalse(updates.isAvailable)
        XCTAssertFalse(updates.canCheck)
    }

    func testBetaIsOffUntilChosen() {
        let updates = UpdateController(defaults: defaults)
        XCTAssertEqual(updates.channels, [])
        updates.receivesBeta = true
        XCTAssertEqual(UpdateController(defaults: defaults).channels, ["beta"])
    }

    func testInstallAndReminderWaitForTheScan() {
        let updates = UpdateController(defaults: defaults)
        var scanning = true, installed = 0
        updates.isScanning = { scanning }
        XCTAssertFalse(updates.shouldShowReminder())
        XCTAssertTrue(updates.hasPostponedReminder)
        XCTAssertTrue(updates.postponeInstall { installed += 1 })
        XCTAssertEqual(installed, 0)
        scanning = false
        updates.scanDidEnd()
        updates.scanDidEnd()
        XCTAssertEqual(installed, 1)
        XCTAssertTrue(updates.shouldShowReminder())
        XCTAssertFalse(updates.postponeInstall { installed += 1 })
    }

    func testCopyThatCannotReplaceItselfExplainsWhatToDo() {
        XCTAssertNil(UpdateController.locationProblem(for: URL(fileURLWithPath: "/Applications/OpenLANScanner.app")))
        let translocated = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/OpenLANScanner.app")
        XCTAssertTrue(UpdateController.locationProblem(for: translocated)?.contains("Applications") ?? false)
    }
}

@MainActor
final class VendorDatabaseModelTests: XCTestCase {
    private struct Offline: VendorDownloading {
        func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDownload {
            throw URLError(.notConnectedToInternet)
        }
    }

    private struct Fixed: VendorDownloading {
        func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> VendorDownload {
            VendorDownload(data: Data("Registry,Assignment,Organization Name,Organization Address\nMA-L,001132,New Name,x\n".utf8))
        }
    }

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ols-vm-\(UUID().uuidString)")

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model(_ downloader: any VendorDownloading) throws -> VendorDatabaseModel {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bundled = folder.appendingPathComponent("bundled.tsv")
        try VendorDatabase(prefixes: ["001132": "Old Name"], version: "1", source: "bundled").serialized().write(to: bundled)
        let registry = VendorRegistry(name: "MA-L", url: URL(string: "https://example.org/a")!, prefixLength: 6, minimumEntries: 1)
        return VendorDatabaseModel(
            store: VendorStore(directory: folder.appendingPathComponent("data"), bundledURL: bundled),
            updater: VendorUpdater(downloader: downloader, registries: [registry])
        )
    }

    func testFailedUpdateKeepsTheWorkingDatabase() async throws {
        let model = try model(Offline())
        model.load()
        await model.waitUntilIdle()
        model.update()
        await model.waitUntilIdle()
        XCTAssertTrue(model.failure?.contains("offline") ?? false)
        XCTAssertTrue(model.failure?.contains("still in use") ?? false)
        XCTAssertEqual(model.directory.vendor(forMAC: "001132000001"), "Old Name")
        XCTAssertFalse(model.isBusy)
    }

    func testUpdateAppliesAndCanBeUndone() async throws {
        let model = try model(Fixed())
        var changes = 0
        model.onChange = { changes += 1 }
        model.load()
        await model.waitUntilIdle()
        model.update()
        await model.waitUntilIdle()
        XCTAssertEqual(model.directory.vendor(forMAC: "001132000001"), "New Name")
        XCTAssertEqual(model.origin, .downloaded)
        XCTAssertNotNil(model.installedAt)
        model.restoreBundled()
        await model.waitUntilIdle()
        XCTAssertEqual(model.directory.vendor(forMAC: "001132000001"), "Old Name")
        XCTAssertEqual(changes, 3)
    }
}
