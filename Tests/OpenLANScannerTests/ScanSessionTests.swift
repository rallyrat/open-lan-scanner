import XCTest
@testable import OpenLANScanner
@testable import OpenLANScannerCore

/// Every model here uses simulated transports, in-memory stores, and a throwaway defaults suite.
@MainActor
final class ScanSessionTests: XCTestCase {
    private struct Interfaces: InterfaceEnumerating {
        var items: [NetworkInterfaceInfo] = [DemoScreenshotCatalog.adapter]
        var ipv6Only = false
        func usableIPv4Interfaces() -> [NetworkInterfaceInfo] { items }
        func isIPv6Only() -> Bool { ipv6Only }
    }

    private var suite = ""
    private var defaults = UserDefaults.standard
    private let favorites = InMemoryFavoritesStore()
    private let history = InMemoryScanHistoryStore()
    private let typesURL = FileManager.default.temporaryDirectory.appendingPathComponent("ols-types-\(UUID().uuidString).json")

    override func setUp() async throws {
        suite = "ols-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: typesURL)
    }

    private func ip(_ last: Int) -> IPv4Address { IPv4Address(string: "203.0.113.\(last)")! }

    private func makeModel(
        open: [IPv4Address: Set<UInt16>] = [:], stallMs: Int = 0, denied: Bool = false,
        interfaces: [NetworkInterfaceInfo] = [DemoScreenshotCatalog.adapter], ipv6Only: Bool = false,
        neighbors: [IPv4Address: String] = [:]
    ) -> (ScanSessionViewModel, SimulatedTCPProbe) {
        let tcp = SimulatedTCPProbe(openPorts: open, denyLocalNetwork: denied)
        tcp.stallMs = stallMs
        let engine = ScanEngine(dependencies: ScanEngineDependencies(
            tcp: tcp, neighbors: StaticNeighborTable(mapping: neighbors),
            hostnames: StaticHostnameResolver(mapping: [:]), vendors: VendorDatabase.empty
        ))
        let model = ScanSessionViewModel(
            engine: engine, interfaceEnumerator: Interfaces(items: interfaces, ipv6Only: ipv6Only),
            favoritesStore: favorites, historyStore: history,
            classificationStore: DeviceClassificationStore(fileURL: typesURL), vendorDatabase: VendorDatabaseModel(store: nil),
            defaults: defaults
        )
        return (model, tcp)
    }

    private func waitUntil(_ condition: () -> Bool, _ message: String = "", line: UInt = #line) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "timed out \(message)", line: line)
    }

    private var fixtures: [HostRecord] {
        [
            HostRecord(ip: ip(1), status: .online, hostname: "Router", macAddress: "02:DE:00:11:22:33"),
            HostRecord(ip: ip(2), status: .online, hostname: "nas"),
            HostRecord(ip: ip(200), status: .unknown, isFavorite: true, customName: "Quiet")
        ]
    }

    // MARK: IPv6

    func testIPv6TargetIsExplainedAndNotScanned() async throws {
        let (model, tcp) = makeModel()
        for text in ["2001:db8::1", "2001:db8::/64", "203.0.113.1, fe80::1%en0"] {
            model.rangeText = text
            model.requestScan()
            XCTAssertEqual(model.rangeError?.contains("IPv6 addresses can’t be scanned"), true, text)
            XCTAssertFalse(model.isScanning)
        }
        XCTAssertEqual(tcp.probeCount, 0)
    }

    func testIPv6OnlyNetworkIsNotReportedAsDisconnected() {
        XCTAssertEqual(makeModel(interfaces: [], ipv6Only: true).0.emptyState, .ipv6Only)
        XCTAssertEqual(makeModel(interfaces: []).0.emptyState, .noInterface)
    }

    func testFailedIPv6FavoritesImportKeepsExistingFavorites() throws {
        let (model, _) = makeModel()
        model.updateFavoriteMetadata(for: ip(5), name: "Kept", notes: "")
        let file = Data(#"[{"ip":"2001:db8::1","customName":"X","notes":"","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]"#.utf8)
        XCTAssertThrowsError(try model.importFavoritesJSON(file)) {
            XCTAssertTrue($0.localizedDescription.contains("IPv6"))
        }
        XCTAssertEqual(try favorites.load().map(\.customName), ["Kept"])
    }

    // MARK: Filters

    func testWordDoesNotMatchMACHex() {
        let (model, _) = makeModel()
        model.hosts = fixtures
        model.filter = HostFilter(searchText: "demo")
        XCTAssertTrue(model.filteredHosts.isEmpty)
        XCTAssertEqual(model.emptyState, .noFilterMatches)
    }

    func testClearFiltersShowsEveryRowEvenWhenNothingResponded() {
        let (model, _) = makeModel()
        model.hosts = [fixtures[2]]
        model.filter = HostFilter(responded: true)
        XCTAssertTrue(model.filteredHosts.isEmpty)
        model.clearFilters()
        XCTAssertEqual(model.filteredHosts.count, 1)
        XCTAssertEqual(model.emptyState, .idleWithResults)
    }

    func testStartupFilterChoices() {
        let model = makeModel().0
        XCTAssertEqual(model.startupFilter, .lastUsed)
        XCTAssertEqual(model.filter, .showAll)
        model.filter = HostFilter(searchText: "router", status: .offline, favoritesOnly: true)
        XCTAssertEqual(makeModel().0.filter, HostFilter(status: .offline, favoritesOnly: true), "search is not kept")

        model.startupFilter = .online
        XCTAssertEqual(makeModel().0.filter, HostFilter(status: .online))
        model.startupFilter = .all
        XCTAssertEqual(makeModel().0.filter, .showAll)
    }

    func testPreviousFilterChoiceCarriesOver() {
        defaults.set(false, forKey: "ols.filter.onlineOnly")
        XCTAssertEqual(makeModel().0.filter, .showAll)
        defaults.set(true, forKey: "ols.filter.onlineOnly")
        XCTAssertEqual(makeModel().0.filter, HostFilter(responded: true))
    }

    func testCountsAndRowsFollowEveryChange() {
        let (model, _) = makeModel()
        model.hosts = fixtures
        XCTAssertEqual(model.counts.summary, "3 devices • 2 online • 1 unknown")
        model.filter.status = .online
        XCTAssertEqual(model.filteredHosts.count, 2)
        model.hosts[2].status = .online
        XCTAssertEqual(model.filteredHosts.count, 3)
        XCTAssertEqual(model.counts.count(.online), 3)
    }

    func testExportFollowsTableOrder() {
        let (model, _) = makeModel()
        model.hosts = fixtures
        model.sortColumn = "ip"
        model.sortAscending = false
        XCTAssertEqual(model.hosts(for: .allResults).map(\.ip), [ip(200), ip(2), ip(1)])
        let csv = ResultExporter.csv(from: model.hosts(for: .allResults)).split(separator: "\n")
        XCTAssertTrue(csv[1].hasPrefix("unknown,203.0.113.200"))
        XCTAssertTrue(csv[0].hasPrefix("status,ip,hostname,mac,vendor,response_ms,latency_kind,services,favorite,custom_name,notes,"))
    }

    // MARK: Device status

    private func scan(_ model: ScanSessionViewModel, _ range: String = "203.0.113.1-5") async throws {
        model.rangeText = range
        model.requestScan()
        try await waitUntil { !model.isScanning }
    }

    /// Moves saved scans into the past, so that the next one counts as a separate visit.
    private func age(_ minutes: Double) throws {
        var saved = try history.load()
        for index in saved.indices { saved[index].createdAt -= minutes * 60 }
        try history.save(saved)
    }

    func testKnownDeviceGoesFromOnlineToUnknownToOffline() async throws {
        let macs = [ip(1): "00:15:6D:00:00:01", ip(2): "00:11:32:00:00:02"]
        try await scan(makeModel(open: [ip(1): [80], ip(2): [445]], neighbors: macs).0)
        try age(30)

        let gone = [ip(1): macs[ip(1)]!]
        let second = makeModel(open: [ip(1): [80]], neighbors: gone).0
        try await scan(second)
        let quiet = try XCTUnwrap(second.hosts.first { $0.ip == ip(2) }, "a device seen before is listed")
        XCTAssertEqual(quiet.status, .unknown, "one silent scan proves nothing")
        XCTAssertEqual(quiet.response, .noResponse)
        XCTAssertNotNil(quiet.lastResponse)
        try age(30)

        let third = makeModel(open: [ip(1): [80]], neighbors: gone).0
        try await scan(third)
        XCTAssertEqual(third.hosts.first { $0.ip == ip(2) }?.status, .offline)
        XCTAssertEqual(third.counts.summary, "2 devices • 1 online • 1 offline")
        XCTAssertEqual(third.history.first?.hosts.map(\.ip), [ip(1)], "remembered devices are not saved as scanned")

        let back = makeModel(open: [ip(1): [80], ip(2): [445]], neighbors: macs).0
        try await scan(back)
        XCTAssertEqual(back.hosts.first { $0.ip == ip(2) }?.status, .online)
    }

    func testStoppedScanLeavesFavoritesUnknown() async throws {
        try favorites.save([FavoriteDevice(ip: ip(3))])
        let (model, _) = makeModel(stallMs: 200)
        model.rangeText = "203.0.113.1-50"
        model.requestScan()
        XCTAssertEqual(model.hosts.first?.status, .scanning)
        model.stopScan()
        XCTAssertEqual(model.hosts.first?.status, .unknown)
        XCTAssertEqual(model.hosts.first?.response, .notChecked)
        try await waitUntil { model.hosts.first?.statusExplanation?.contains("did not finish") == true }
    }

    // MARK: Device types and appearance

    func testChosenDeviceTypeSurvivesRelaunchAndCanBeRemoved() {
        let (model, _) = makeModel()
        model.hosts = fixtures
        model.setClassification(DeviceClassification(category: .server, icon: .nas), for: model.hosts[0])
        let relaunched = makeModel().0
        relaunched.hosts = fixtures
        relaunched.reloadFavorites()
        relaunched.setClassification(DeviceClassification(category: .printer), for: relaunched.hosts[1])
        XCTAssertEqual(relaunched.hosts[0].classification, DeviceClassification(category: .server, icon: .nas))
        XCTAssertEqual(relaunched.hosts[0].categorySymbol, DeviceCategory.nas.symbol)
        XCTAssertEqual(relaunched.hosts[1].categoryAssessment.category, .printer)
        relaunched.setClassification(nil, for: relaunched.hosts[0])
        XCTAssertNil(relaunched.hosts[0].classification)
        XCTAssertEqual(relaunched.hosts[0].categoryAssessment.category, .router, "back to the automatic type")
    }

    func testIconAppearanceSurvivesRelaunch() {
        let model = makeModel().0
        XCTAssertEqual(model.iconAppearance, IconAppearance(showLogos: true, showDeviceTypes: true, monochrome: false, adaptsToAppearance: true))
        model.iconAppearance = IconAppearance(showLogos: false, showDeviceTypes: false, monochrome: true, adaptsToAppearance: false)
        XCTAssertEqual(makeModel().0.iconAppearance, model.iconAppearance)
    }

    func testSelectionInspectorAndExportFollowVisibleRows() {
        let (model, _) = makeModel()
        model.hosts = fixtures
        model.clearFilters()
        model.selectedHostIDs = [ip(1).dotted, ip(200).dotted]
        model.selectedHostID = ip(200).dotted
        XCTAssertEqual(model.hosts(for: .selectedRows).count, 2)

        model.filter.responded = true
        XCTAssertNil(model.selectedHost, "a hidden device must not stay in the inspector")
        XCTAssertEqual(model.hosts(for: .selectedRows).map(\.ip), [ip(1)])
        XCTAssertEqual(model.hosts(for: .filteredResults).count, 2)
        XCTAssertEqual(model.hosts(for: .allResults).count, 3)

        model.clearFilters()
        XCTAssertEqual(model.selectedHost?.ip, ip(200))
    }

    // MARK: Range validation

    func testInvalidRangeGivesInlineGuidanceAndSendsNothing() async throws {
        let (model, tcp) = makeModel()
        for bad in ["invalid", "", " , ", "203.0.113.0/40", "203.0.113.9-3", "10.0.0.0/8"] {
            model.rangeText = bad
            let focus = model.rangeFocusRequests
            model.requestScan()
            XCTAssertNotNil(model.rangeError, bad)
            XCTAssertEqual(model.rangeFocusRequests, focus + 1, bad)
            XCTAssertNil(model.errorMessage, bad)
            XCTAssertFalse(model.isScanning, bad)
            XCTAssertFalse(model.showLargeRangeConfirm, bad)
            model.confirmLargeRangeScan()
            XCTAssertFalse(model.isScanning, bad)
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(tcp.probeCount, 0)
        XCTAssertTrue(model.rangeError?.contains(DemoScreenshotCatalog.adapter.suggestedScanExpression) ?? false)
    }

    func testGuidanceAppearsOnSubmitAndClearsWhenFixed() {
        let (model, _) = makeModel()
        model.rangeText = "203.0."
        XCTAssertNil(model.rangeError, "typing alone must not show an error")
        model.requestScan()
        XCTAssertNotNil(model.rangeError)
        model.rangeText = "203.0.113.1"
        XCTAssertNil(model.rangeError)
    }

    func testGuidanceExampleIsAlwaysValid() {
        for interfaces in [[], [DemoScreenshotCatalog.adapter]] {
            let (model, _) = makeModel(interfaces: interfaces)
            XCTAssertNil(ScanSessionViewModel.guidance(for: model.exampleRange, example: ""))
        }
    }

    func testLargeRangeNeedsConfirmationAndRunsExactlyWhatWasConfirmed() async throws {
        let (model, tcp) = makeModel()
        model.preferences.largeRangeWarningThreshold = 4
        model.rangeText = "203.0.113.1-4"
        model.requestScan()
        XCTAssertTrue(model.showLargeRangeConfirm)
        XCTAssertEqual(model.pendingAddressCount, 4)
        XCTAssertEqual(tcp.probeCount, 0)
        model.rangeText = "203.0.113.1-200"
        model.confirmLargeRangeScan()
        XCTAssertEqual(model.progress.total, 4)
        try await waitUntil { !model.isScanning }
    }

    // MARK: Scanning and history

    func testScanSavesTheScannedRangeNotLaterEdits() async throws {
        let (model, _) = makeModel(open: [ip(1): [80]], stallMs: 5)
        model.rangeText = "203.0.113.1-3"
        model.requestScan()
        model.rangeText = "198.51.100.1-9"
        try await waitUntil { !model.isScanning }
        XCTAssertEqual(model.hosts.map(\.ip), [ip(1)])
        XCTAssertEqual(model.history.first?.targetExpression, "203.0.113.1-3")
        XCTAssertEqual(try history.load().count, 1)
    }

    func testStoppedScanIsNotSaved() async throws {
        let (model, _) = makeModel(stallMs: 200)
        model.rangeText = "203.0.113.1-50"
        model.requestScan()
        XCTAssertEqual(model.emptyState, .scanning)
        try await Task.sleep(for: .milliseconds(50))
        model.stopScan()
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.emptyState, .stopped)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(model.statusMessage.contains("stopped"))
    }

    func testStopWithoutScanDoesNothing() {
        let (model, _) = makeModel()
        model.stopScan()
        XCTAssertEqual(model.statusMessage, "Ready")
        XCTAssertEqual(model.emptyState, .firstLaunch)
    }

    func testBlockedLocalNetworkIsNotSavedAsAnEmptyNetwork() async throws {
        let (model, _) = makeModel(denied: true)
        model.rangeText = "203.0.113.1-3"
        model.requestScan()
        try await waitUntil { !model.isScanning }
        XCTAssertEqual(model.emptyState, .permissionDenied)
        XCTAssertTrue(model.history.isEmpty)
    }

    func testNoResponsesAndNoInterfaceStates() async throws {
        let (model, _) = makeModel()
        model.rangeText = "203.0.113.1-3"
        model.requestScan()
        try await waitUntil { !model.isScanning }
        XCTAssertEqual(model.emptyState, .noDevices)
        XCTAssertEqual(makeModel(interfaces: []).0.emptyState, .noInterface)
    }

    // MARK: Favorites and persistence

    func testFavoriteEditsPersistAndClearingNameRestoresHostname() {
        let (model, _) = makeModel()
        model.hosts = [fixtures[0]]
        model.updateFavoriteMetadata(for: ip(1), name: "Gateway", notes: "Rack 1")
        XCTAssertEqual(model.hosts[0].displayName, "Gateway")
        XCTAssertEqual(try favorites.load().first?.macAddress, "02:DE:00:11:22:33")
        model.updateFavoriteMetadata(for: ip(1), name: "", notes: "")
        XCTAssertEqual(model.hosts[0].displayName, "Router")
        XCTAssertNil(model.hosts[0].notes)
        model.toggleFavorite(model.hosts[0])
        XCTAssertFalse(model.hosts[0].isFavorite)
        XCTAssertTrue(try favorites.load().isEmpty)
    }

    func testLayoutSortAndDensitySurviveRelaunch() {
        let (model, _) = makeModel()
        model.tableLayout.setVisible(.vendor, false)
        model.tableLayout.setUserWidth(240, for: .hostname)
        model.sortColumn = "ip"
        model.sortAscending = false
        model.compactTableDensity = true
        let relaunched = makeModel().0
        XCTAssertEqual(relaunched.tableLayout, model.tableLayout)
        XCTAssertEqual(relaunched.sortColumn, "ip")
        XCTAssertFalse(relaunched.sortAscending)
        XCTAssertTrue(relaunched.compactTableDensity)
    }

    // MARK: Demo isolation and commands

    func testDemoModelUsesOnlyFixturesAndOpensNothing() async throws {
        let model = DemoScreenshotCatalog.makeModel()
        XCTAssertTrue(model.isDemo)
        XCTAssertEqual(model.interfaces, [DemoScreenshotCatalog.adapter])
        XCTAssertEqual(model.history.count, 3)
        let host = try XCTUnwrap(model.selectedHost)
        for command in DeviceCommand.allCases {
            model.perform(command, on: host)
            XCTAssertTrue(model.actionBanner?.hasPrefix("Demo:") ?? false, command.title)
        }
    }

    func testDemoHistoryShowsEveryKindOfChange() throws {
        let scans = DemoScreenshotCatalog.history()
        let result = ScanHistory.compare(older: scans[1], newer: scans[0])
        XCTAssertEqual(result.scope, .identical)
        XCTAssertEqual(result.newlyObserved.count, 1)
        XCTAssertEqual(result.previouslyObservedNoResponse.count, 1)
        XCTAssertEqual(result.changedLabels.count, 1)
        XCTAssertEqual(result.changedAddresses.count, 1)
        XCTAssertEqual(result.identityConflicts.count, 1)
        XCTAssertEqual(result.changedServices.count, 1)
    }

    func testSuggestedCommandsFollowServices() {
        func suggested(_ ports: [UInt16]) -> [DeviceCommand] {
            DeviceCommand.suggested(for: HostRecord(
                ip: ip(1), services: ports.map { DiscoveredService(name: "x", port: $0) }
            ))
        }
        XCTAssertEqual(suggested([80, 443]), [.https])
        XCTAssertEqual(suggested([22, 80]), [.http, .ssh])
        XCTAssertTrue(suggested([]).isEmpty)
        XCTAssertFalse(DeviceCommand.wake.isAvailable(for: HostRecord(ip: ip(1))))
    }

    func testUnreadableHistoryIsKeptBeforeBeingReplaced() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ols-\(UUID().uuidString).json")
        let copy = url.appendingPathExtension("unreadable")
        defer { [url, copy].forEach { try? FileManager.default.removeItem(at: $0) } }
        try Data("not json".utf8).write(to: url)
        let store = FileScanHistoryStore(fileURL: url)
        XCTAssertThrowsError(try store.load())
        try store.save([])
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "not json")
    }
}
