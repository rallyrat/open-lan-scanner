import AppKit
import Foundation
import Observation
import OpenLANScannerCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class ScanSessionViewModel {
    /// Sentinel picker value: scan every scannable interface subnet.
    static let allInterfacesID = "__all_interfaces__"

    var interfaces: [NetworkInterfaceInfo] = []
    private var isIPv6Only = false
    var selectedInterfaceID: String?
    var rangeText: String = "" {
        // Once guidance is showing, keep it current so it clears as soon as the range is valid.
        didSet { if rangeError != nil { rangeError = Self.guidance(for: rangeText, example: exampleRange) } }
    }
    /// Inline guidance under the range field. Set only after someone tries to submit.
    private(set) var rangeError: String?
    /// Incremented when a control should take keyboard focus.
    private(set) var rangeFocusRequests = 0
    private(set) var searchFocusRequests = 0
    /// Current table filter. Saved without its search text, for "Last used filters".
    var filter: HostFilter {
        didSet {
            derived = nil
            if filter.criteria != oldValue.criteria, let data = try? JSONEncoder().encode(filter) {
                defaults.set(data, forKey: "ols.filter.last")
            }
        }
    }
    /// The view each launch begins with.
    var startupFilter: StartupFilter {
        didSet { defaults.set(startupFilter.rawValue, forKey: "ols.filter.startup") }
    }
    var hosts: [HostRecord] = [] { didSet { derived = nil } }
    /// Filtered rows and counts, worked out once per change however often views ask.
    @ObservationIgnored private var derived: (visible: [HostRecord], counts: ResultCounts)?
    var selectedHostID: String?
    var progress = ScanProgress()
    var isScanning = false
    var statusMessage: String = "Ready"
    var errorMessage: String?
    var permissionWarning: String?
    var actionBanner: String?
    var showLargeRangeConfirm = false
    /// Range awaiting large-scan confirmation. Exactly this range runs if it is confirmed.
    private(set) var pendingScan: AddressRangeExpansion?
    var pendingAddressCount: Int { pendingScan?.count ?? 0 }
    var showHistory = false
    /// Device whose favorite name and notes are being edited in a sheet.
    var favoriteBeingEdited: HostRecord?
    var preferences: ScanPreferences
    var showInspector = true
    var elapsed: TimeInterval = 0
    var rangeEditedManually = false
    var selectedHostIDs: Set<String> = []
    var history: [ScanSnapshot] = []
    var historyRetention: Int {
        didSet { defaults.set(historyRetention, forKey: "ols.history.retention") }
    }
    let vendorDatabase: VendorDatabaseModel
    var iconAppearance: IconAppearance {
        didSet { iconAppearance.save(to: defaults) }
    }
    /// When the results on screen were gathered.
    private(set) var resultsDate: Date?
    /// Compact results-table density (persisted).
    var compactTableDensity: Bool {
        didSet { defaults.set(compactTableDensity, forKey: "ols.table.compact") }
    }
    /// Column order, visibility, and user-chosen widths (persisted).
    var tableLayout: ResultsTableLayout {
        didSet { if tableLayout != oldValue { tableLayout.save(to: defaults) } }
    }
    var sortColumn: String {
        didSet { defaults.set(sortColumn, forKey: "ols.sort.column") }
    }
    var sortAscending: Bool {
        didSet { defaults.set(sortAscending, forKey: "ols.sort.ascending") }
    }

    enum EmptyStateKind: Equatable {
        case firstLaunch
        case noInterface
        case ipv6Only
        case scanning
        case stopped
        case noDevices
        case permissionDenied
        case noFilterMatches
        case idleWithResults
    }

    enum ExportScope {
        case allResults
        case filteredResults
        case selectedRows
    }

    private let defaults: UserDefaults
    private let engine: ScanEngine
    private let interfaceEnumerator: InterfaceEnumerating
    private let favoritesStore: FavoritesStoring
    private let preferencesStore: PreferencesStoring
    private var historyStore: ScanHistoryStoring
    private var favorites: [FavoriteDevice] = []
    private var scanStartedAt: Date?
    private var elapsedTimer: Timer?
    private var activeGeneration: UUID?
    private var scanConsumerTask: Task<Void, Never>?
    private var hasCompletedScan = false
    private var classifications: [String: DeviceClassification] = [:]
    private let classificationStore: DeviceClassificationStore
    /// Target of the running scan. The field stays editable, so history must not read it later.
    private(set) var activeTarget = ""
    /// True only for the mock-backed model created by `--demo-ui` / `OLS_DEMO_UI=1`.
    let isDemo: Bool

    init(
        engine: ScanEngine? = nil,
        interfaceEnumerator: InterfaceEnumerating = SystemInterfaceEnumerator(),
        favoritesStore: FavoritesStoring? = nil,
        preferencesStore: PreferencesStoring? = nil,
        historyStore: ScanHistoryStoring? = nil,
        classificationStore: DeviceClassificationStore? = nil,
        vendorDatabase: VendorDatabaseModel? = nil,
        defaults: UserDefaults = .standard,
        isDemo: Bool = false
    ) {
        let vendorDatabase = vendorDatabase ?? VendorDatabaseModel(store: try? VendorStore.standard())
        self.vendorDatabase = vendorDatabase
        self.engine = engine ?? ScanEngine(dependencies: .production(vendors: vendorDatabase.directory))
        self.classificationStore = classificationStore
            ?? (try? DeviceClassificationStore.applicationSupport())
            ?? DeviceClassificationStore(fileURL: nil)
        self.interfaceEnumerator = interfaceEnumerator
        self.defaults = defaults
        self.isDemo = isDemo
        let preferencesStore = preferencesStore ?? UserDefaultsPreferencesStore(defaults: defaults)
        self.preferencesStore = preferencesStore
        preferences = preferencesStore.load()
        self.favoritesStore = favoritesStore
            ?? (try? FileFavoritesStore.applicationSupportStore())
            ?? InMemoryFavoritesStore()
        // The view model applies the user's retention; the store only enforces the upper bound.
        self.historyStore = historyStore
            ?? (try? FileScanHistoryStore.applicationSupportStore(retentionLimit: Self.maxHistoryRetention))
            ?? InMemoryScanHistoryStore(retentionLimit: Self.maxHistoryRetention)

        let startup = Self.savedStartupFilter(defaults)
        startupFilter = startup
        let lastUsed = defaults.data(forKey: "ols.filter.last").flatMap { try? JSONDecoder().decode(HostFilter.self, from: $0) }
        filter = startup.filter(lastUsed: lastUsed ?? .showAll)
        iconAppearance = IconAppearance.load(from: defaults)
        let savedRetention = defaults.object(forKey: "ols.history.retention") as? Int ?? 50
        historyRetention = min(Self.maxHistoryRetention, max(5, savedRetention))
        compactTableDensity = defaults.bool(forKey: "ols.table.compact")
        tableLayout = ResultsTableLayout.load(from: defaults)
        sortColumn = defaults.string(forKey: "ols.sort.column") ?? "hostname"
        sortAscending = defaults.object(forKey: "ols.sort.ascending") as? Bool ?? true

        refreshInterfaces(selectPreferred: true)
        reloadFavorites()
        reloadHistory()
        reloadClassifications()
        vendorDatabase.onChange = { [weak self] in self?.refreshVendors() }
        vendorDatabase.load()
    }

    /// Before 0.3.0 the only choice was a switch for "Responded only".
    private static func savedStartupFilter(_ defaults: UserDefaults) -> StartupFilter {
        if let saved = defaults.string(forKey: "ols.filter.startup").flatMap(StartupFilter.init) { return saved }
        switch defaults.object(forKey: "ols.filter.onlineOnly") as? Bool {
        case true?: return .responded
        case false?: return .all
        case nil: return .lastUsed
        }
    }

    static let maxHistoryRetention = 200
    static let localNetworkDeniedMessage =
        "Local Network access is off. Turn on Open LAN Scanner in System Settings → Privacy & Security → Local Network."

    /// Names manufacturers again after the database changed.
    private func refreshVendors() {
        guard preferences.lookupVendors else { return }
        var updated = hosts
        for index in updated.indices {
            guard let mac = updated[index].macAddress else { continue }
            updated[index].vendor = vendorDatabase.directory.vendor(forMAC: mac)
        }
        if updated != hosts { hosts = updated }
    }

    var selectedInterface: NetworkInterfaceInfo? {
        guard !scanAllInterfaces else { return nil }
        return interfaces.first(where: { $0.id == selectedInterfaceID })
    }

    var scanAllInterfaces: Bool {
        selectedInterfaceID == Self.allInterfacesID
    }

    /// The device shown in the inspector. A device hidden by the current filter is not selected,
    /// so the inspector, commands, and export can never act on a row the user cannot see.
    var selectedHost: HostRecord? {
        guard let host = hosts.first(where: { $0.id == selectedHostID }) else { return nil }
        return filter.apply(to: [host]).first
    }

    /// Every selected row that is currently visible.
    var selectedHosts: [HostRecord] {
        let ids = selectedHostIDs.isEmpty ? Set([selectedHostID].compactMap { $0 }) : selectedHostIDs
        guard !ids.isEmpty else { return [] }
        return tableOrder(filter.apply(to: hosts.filter { ids.contains($0.id) }))
    }

    /// Combined subnet expression for all up, non-loopback interfaces.
    var allInterfacesScanExpression: String {
        interfaces.combinedScanExpression(includeVPN: true)
    }

    var filteredHosts: [HostRecord] { results.visible }
    /// Totals over every result, whatever the filter shows.
    var counts: ResultCounts { results.counts }

    private var results: (visible: [HostRecord], counts: ResultCounts) {
        // Read both properties first, so views that only touch the cache still observe them.
        let (hosts, filter) = (hosts, filter)
        if let derived { return derived }
        let fresh = (filter.apply(to: hosts), ResultCounts(hosts))
        derived = fresh
        return fresh
    }

    private func tableOrder(_ rows: [HostRecord]) -> [HostRecord] {
        ResultsTableView.sorted(rows, column: .init(rawValue: sortColumn) ?? .hostname, ascending: sortAscending)
    }

    /// Show every row. Used by the toolbar, menu command, and empty state alike.
    func clearFilters() {
        filter = .showAll
    }

    func focusSearch() { searchFocusRequests += 1 }
    func focusRange() { rangeFocusRequests += 1 }

    var emptyState: EmptyStateKind {
        if isScanning { return .scanning }
        let responded = hosts.contains { $0.response == .responded }
        if hasCompletedScan, !responded, permissionWarning != nil { return .permissionDenied }
        if !hosts.isEmpty {
            guard filteredHosts.isEmpty else { return .idleWithResults }
            let onlyHidesSilentRows = !responded && filter == HostFilter(responded: true)
            return onlyHidesSilentRows && hasCompletedScan ? .noDevices : .noFilterMatches
        }
        if !interfaces.contains(where: \.isUp) { return isIPv6Only ? .ipv6Only : .noInterface }
        if progress.phase == .stopped { return .stopped }
        return hasCompletedScan ? .noDevices : .firstLaunch
    }

    /// Replaces the results with fictional fixtures. Only meaningful for the demo model.
    func loadDemoResults(_ records: [HostRecord], completed: Bool = true) {
        precondition(isDemo)
        hosts = records
        hasCompletedScan = completed
        resultsDate = completed ? Date() : nil
        let responded = records.filter { $0.response == .responded }.count
        progress = ScanProgress(
            completed: completed ? 254 : 0, total: completed ? 254 : 0,
            onlineCount: responded, phase: completed ? .completed : .idle
        )
        elapsed = completed ? 4.2 : 0
        statusMessage = "Demo data. No network probes are sent."
        permissionWarning = nil
        errorMessage = nil
        actionBanner = nil
    }

    func select(ip: String) {
        guard let host = hosts.first(where: { $0.ip.dotted == ip }) else { return }
        selectedHostID = host.id
        selectedHostIDs = [host.id]
    }

    func refreshInterfaces(selectPreferred: Bool) {
        interfaces = interfaceEnumerator.usableIPv4Interfaces()
        isIPv6Only = interfaceEnumerator.isIPv6Only()
        let hadAll = selectedInterfaceID == Self.allInterfacesID
        if hadAll {
            if rangeText.isEmpty || !rangeEditedManually {
                rangeText = allInterfacesScanExpression
            }
        } else if selectPreferred || selectedInterfaceID == nil
            || !(interfaces.contains(where: { $0.id == selectedInterfaceID })) {
            if let preferred = (interfaceEnumerator as? SystemInterfaceEnumerator)?.preferredInterface()
                ?? interfaces.first(where: { $0.isUp && !$0.isLikelyVPN })
                ?? interfaces.first {
                selectedInterfaceID = preferred.id
                if rangeText.isEmpty || !rangeEditedManually {
                    rangeText = preferred.suggestedScanExpression
                }
            }
        }
    }

    func applySelectedInterfaceSubnet() {
        rangeEditedManually = false
        if scanAllInterfaces {
            rangeText = allInterfacesScanExpression
            let count = interfaces.scannableCount
            statusMessage = count == 0
                ? "No scannable interfaces"
                : "Using \(count) interface subnet\(count == 1 ? "" : "s")"
            return
        }
        guard let iface = selectedInterface else { return }
        rangeText = iface.suggestedScanExpression
        statusMessage = "Using subnet for \(iface.displayName)"
    }

    func suggestRangeForSelectedInterfaceIfAppropriate() {
        guard !rangeEditedManually else { return }
        if scanAllInterfaces {
            rangeText = allInterfacesScanExpression
            return
        }
        guard let iface = selectedInterface else { return }
        rangeText = iface.suggestedScanExpression
    }

    func applyClassC() {
        let seed: IPv4Address
        if let parsed = try? AddressRangeParser.parse(rangeText), let first = parsed.addresses.first {
            seed = first
        } else if let iface = selectedInterface {
            seed = iface.ipv4
        } else if let first = interfaces.first(where: \.isScannable) {
            seed = first.ipv4
        } else {
            return
        }
        let bounds = AddressRangeParser.classCRange(containing: seed)
        rangeText = AddressRangeParser.expression(from: bounds.start, to: bounds.end)
        rangeEditedManually = true
    }

    func savePreferences() {
        do {
            try preferencesStore.saveThrowing(preferences)
        } catch {
            errorMessage = "Could not save preferences: \(error.localizedDescription)"
        }
    }

    func reloadFavorites() {
        do {
            favorites = try favoritesStore.load()
            applyFavoritesOverlay()
        } catch {
            errorMessage = "Could not load favorites: \(error.localizedDescription)"
            favorites = []
        }
    }

    func reloadHistory() {
        do {
            history = try historyStore.load()
        } catch {
            errorMessage = "Could not load scan history: \(error.localizedDescription)"
            history = []
        }
    }

    func clearHistory() {
        history = []
        do {
            try historyStore.save([])
            showAction("Scan history cleared")
        } catch {
            errorMessage = "Could not clear history: \(error.localizedDescription)"
        }
    }

    func compareHistory(older: UUID?, newer: UUID?) -> ScanComparison? {
        guard let older, let newer,
              let a = history.first(where: { $0.id == older }),
              let b = history.first(where: { $0.id == newer })
        else { return nil }
        return ScanHistory.compare(older: a, newer: b)
    }

    func copySelectedRows() {
        let rows = selectedHosts
        guard !rows.isEmpty else {
            showAction("Nothing selected to copy")
            return
        }
        let lines = rows.map { host in
            [
                host.status.displayLabel,
                host.ip.dotted,
                host.displayName,
                host.macAddress ?? "",
                host.vendorLabel ?? "",
                host.services.map { "\($0.name):\($0.port)" }.joined(separator: " ")
            ].joined(separator: "\t")
        }
        DeviceActions.copyToPasteboard(lines)
        showAction(rows.count == 1 ? "Copied 1 row" : "Copied \(rows.count) rows")
    }

    func copySelectedIPs() {
        let ips = selectedHosts.map(\.ip.dotted)
        guard !ips.isEmpty else {
            showAction("Nothing selected to copy")
            return
        }
        DeviceActions.copyToPasteboard(ips)
        showAction(ips.count == 1 ? "Copied \(ips[0])" : "Copied \(ips.count) IP addresses")
    }

    func hosts(for scope: ExportScope) -> [HostRecord] {
        switch scope {
        case .allResults:
            return tableOrder(hosts)
        case .filteredResults:
            return tableOrder(filteredHosts)
        case .selectedRows:
            return selectedHosts
        }
    }

    func importOUIDataset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an IEEE registry CSV, or a CSV with Assignment and Organization columns. Its entries are added to the bundled database."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        vendorDatabase.importCSV(from: url)
    }

    // MARK: - Device types

    private func reloadClassifications() {
        do {
            classifications = try classificationStore.load()
        } catch {
            errorMessage = "Could not load device types: \(error.localizedDescription)"
        }
    }

    /// Pass nil to go back to the type the app works out.
    func setClassification(_ classification: DeviceClassification?, for host: HostRecord) {
        classifications[host.ip.dotted] = nil
        classifications[DeviceClassificationStore.key(ip: host.ip, macAddress: host.macAddress)] = classification
        do {
            try classificationStore.save(classifications)
        } catch {
            errorMessage = "Could not save the device type: \(error.localizedDescription)"
        }
        for index in hosts.indices { applyClassification(&hosts[index]) }
    }

    private func applyClassification(_ host: inout HostRecord) {
        host.classification = DeviceClassificationStore.find(classifications, ip: host.ip, macAddress: host.macAddress)
    }

    func toggleFavorite(_ host: HostRecord) {
        if let index = favorites.firstIndex(where: { $0.ip == host.ip }) {
            favorites.remove(at: index)
        } else {
            favorites.append(
                FavoriteDevice(
                    ip: host.ip,
                    macAddress: host.macAddress,
                    customName: host.customName ?? host.hostname ?? "",
                    notes: host.notes ?? ""
                )
            )
        }
        persistFavorites()
        applyFavoritesOverlay()
    }

    func updateFavoriteMetadata(for ip: IPv4Address, name: String, notes: String) {
        if let index = favorites.firstIndex(where: { $0.ip == ip }) {
            favorites[index].customName = name
            favorites[index].notes = notes
            favorites[index].updatedAt = Date()
        } else {
            let mac = hosts.first(where: { $0.ip == ip })?.macAddress
            favorites.append(FavoriteDevice(ip: ip, macAddress: mac, customName: name, notes: notes))
        }
        persistFavorites()
        applyFavoritesOverlay()
    }

    func exportFavoritesJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(favorites)
    }

    func importFavoritesJSON(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let imported = try decoder.decode([FavoriteDevice].self, from: data)
        let validated = try FavoriteDevice.validateAndDeduplicate(imported)
        var map: [UInt32: FavoriteDevice] = [:]
        for item in favorites {
            map[item.ip.rawValue] = item
        }
        for item in validated {
            map[item.ip.rawValue] = item
        }
        favorites = Array(map.values).sorted { $0.ip < $1.ip }
        try favoritesStore.save(favorites)
        applyFavoritesOverlay()
        showAction("Imported \(validated.count) favorite(s)")
    }

    private func persistFavorites() {
        do {
            try favoritesStore.save(favorites)
        } catch {
            errorMessage = "Could not save favorites: \(error.localizedDescription)"
        }
    }

    private func persistHistorySnapshot(progress: ScanProgress) {
        let snapshot = ScanSnapshot(
            targetExpression: activeTarget,
            interfaceNote: progress.interfaceNote ?? selectedInterface?.menuLabel,
            onlineCount: progress.onlineCount,
            probedCount: progress.total,
            preferencesSummary: scanSummary,
            // Devices listed only from memory were not part of this scan.
            hosts: hosts.filter { $0.response == .responded || $0.isFavorite }.map(ScanHostSnapshot.init(from:))
        )
        history.insert(snapshot, at: 0)
        if history.count > historyRetention {
            history = Array(history.prefix(historyRetention))
        }
        do {
            try historyStore.save(history)
        } catch {
            errorMessage = "Could not save scan history: \(error.localizedDescription)"
        }
    }

    private func preferencesSummaryLine() -> String {
        let discovery = preferences.enabledDiscoveryPorts.map(String.init).joined(separator: ",")
        let services = preferences.enabledServicePorts.map { "\($0.name):\($0.port)" }.joined(separator: ",")
        return "discovery=[\(discovery)] services=[\(services)] icmp=\(preferences.attemptICMP) bonjour=\(preferences.browseBonjour)"
    }

    /// Example used in guidance: the selected network's own range when there is one.
    var exampleRange: String {
        let own = selectedInterface?.suggestedScanExpression ?? ""
        return own.isEmpty ? "192.168.1.1-192.168.1.254" : own
    }

    /// Explains why a range cannot be scanned, or nil when it can.
    static func guidance(for text: String, example: String) -> String? {
        do {
            _ = try AddressRangeParser.parse(text)
            return nil
        } catch AddressParseError.tooManyAddresses {
            return "That range is too large. Scan up to \(AddressRangeParser.absoluteMaxAddresses.formatted()) addresses at a time, for example \(example)."
        } catch AddressParseError.ipv6Unsupported {
            return "IPv6 addresses can’t be scanned. Use IPv4, for example \(example)."
        } catch AddressParseError.empty {
            return "Enter a range to scan, for example \(example)."
        } catch {
            let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return "\(reason). Try \(example)."
        }
    }

    /// The only way to begin a scan. Buttons, Return, and menu commands all arrive here.
    func requestScan() {
        errorMessage = nil
        showLargeRangeConfirm = false
        pendingScan = nil
        guard let expansion = try? AddressRangeParser.parse(rangeText) else {
            rangeError = Self.guidance(for: rangeText, example: exampleRange)
            focusRange()
            return
        }
        rangeError = nil
        if expansion.count >= preferences.largeRangeWarningThreshold {
            pendingScan = expansion
            showLargeRangeConfirm = true
        } else {
            startScan(expansion)
        }
    }

    func confirmLargeRangeScan() {
        showLargeRangeConfirm = false
        guard let expansion = pendingScan else { return }
        pendingScan = nil
        startScan(expansion)
    }

    func stopScan() {
        guard isScanning else { return }
        scanConsumerTask?.cancel()
        scanConsumerTask = nil
        activeGeneration = nil
        Task {
            await engine.cancel()
        }
        isScanning = false
        progress.phase = .stopped
        stopElapsed()
        statusMessage = "Scan stopped after \(progress.completed) of \(progress.total) addresses. Not saved to history."
        settleStoppedScan()
    }

    func markRangeEdited() {
        rangeEditedManually = true
    }

    func showAction(_ message: String) {
        actionBanner = message
    }

    private func startScan(_ expansion: AddressRangeExpansion) {
        let addresses = expansion.addresses
        activeTarget = expansion.expression
        scanConsumerTask?.cancel()
        activeGeneration = nil
        permissionWarning = nil
        actionBanner = nil
        // Selection is kept by address and reappears if the same device responds again.
        hosts = favoriteSeeds()
        resultsDate = nil
        isScanning = true
        progress = ScanProgress(total: addresses.count, phase: .running)
        statusMessage = "Scanning \(addresses.count) addresses…"
        scanStartedAt = Date()
        startElapsed()

        let iface = selectedInterface
        // Multi-subnet scans must not bind to a single interface (other subnets would miss).
        let constraint: ScanInterfaceConstraint
        var note: String?
        if scanAllInterfaces {
            constraint = .none
            let names = interfaces.filter(\.isScannable).map(\.displayName)
            note = names.isEmpty
                ? "All interfaces — none available"
                : "All interfaces (\(names.joined(separator: ", ")))"
        } else if let iface {
            constraint = ScanInterfaceConstraint(bsdName: iface.name, ipv4: iface.ipv4)
            note = iface.menuLabel
            if !iface.isUp {
                note = (note ?? "") + " — adapter appears down; results may be incomplete."
            }
            if iface.isLikelyVPN {
                note = (note ?? "") + " — VPN interfaces may not reflect LAN neighbors."
            }
        } else {
            constraint = .none
            note = "No interface selected; scanning without interface binding."
        }

        let configuration = ScanConfiguration(
            addresses: addresses,
            preferences: preferences,
            interface: constraint,
            interfaceNote: note,
            knownAddresses: knownAddresses(in: addresses)
        )
        scanAddresses = Set(addresses.map(\.rawValue))
        scanSummary = preferencesSummaryLine()

        scanConsumerTask = Task {
            let stream = await engine.scan(configuration: configuration)
            for await event in stream {
                if Task.isCancelled { break }
                if activeGeneration == nil {
                    activeGeneration = event.generation
                } else if event.generation != activeGeneration {
                    continue
                }
                if !event.isEnrichmentOnly {
                    progress = event.progress
                }
                if let host = event.host {
                    upsert(host)
                }
                if event.progress.localNetworkDenied {
                    permissionWarning = Self.localNetworkDeniedMessage
                }
                if event.progress.isFinished {
                    let conclusive = event.progress.phase == .completed && !event.progress.localNetworkDenied
                    let settled = await assessed(conclusive: conclusive)
                    // Stopping, or starting another scan, may have happened during the wait.
                    guard !Task.isCancelled, activeGeneration == event.generation else { break }
                    hosts = settled
                    resultsDate = Date()
                    isScanning = false
                    hasCompletedScan = true
                    stopElapsed()
                    switch event.progress.phase {
                    case .stopped:
                        statusMessage = "Scan stopped. Not saved to history."
                    case .failed:
                        statusMessage = "Scan failed"
                    default:
                        statusMessage = "\(event.progress.onlineCount) responded of \(event.progress.total) addresses checked"
                        // Blocked probes say nothing about the network, so they must not enter history.
                        if event.progress.localNetworkDenied {
                            statusMessage += ". Not saved: Local Network access is blocked."
                        } else {
                            persistHistorySnapshot(progress: event.progress)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Device status

    /// Addresses of the latest scan.
    private var scanAddresses: Set<UInt32> = []
    /// Discovery settings of the latest scan. Settings can change while it runs.
    private var scanSummary = ""

    /// Devices worth a look in the neighbor table when they stay silent.
    private func knownAddresses(in addresses: [IPv4Address]) -> Set<IPv4Address> {
        let known = Set(favorites.map(\.ip))
            .union(history.prefix(40).flatMap { $0.hosts.filter(\.responded).map(\.ip) })
        return known.isEmpty ? [] : known.intersection(addresses)
    }

    /// Current results with status, last response, and remembered devices worked out from history.
    private func assessed(conclusive: Bool) async -> [HostRecord] {
        let scan = DeviceStatusClassifier.CurrentScan(
            finishedAt: Date(), addresses: scanAddresses,
            preferencesSummary: scanSummary, isConclusive: conclusive
        )
        let (hosts, history, vendors) = (hosts, history, preferences.lookupVendors ? vendorDatabase.directory : nil)
        let result = await Task.detached(priority: .userInitiated) {
            DeviceStatusClassifier(scan: scan, hosts: hosts, history: history).classify(hosts).map { host in
                var host = host
                if host.vendor == nil, let mac = host.macAddress { host.vendor = vendors?.vendor(forMAC: mac) }
                return host
            }
        }.value
        return result.map { host in
            var host = host
            decorate(&host)
            return host
        }
    }

    private func settleStoppedScan() {
        let stopped = Date()
        resultsDate = stopped
        for index in hosts.indices where hosts[index].status == .scanning {
            hosts[index].status = .unknown
            hosts[index].response = .notChecked
        }
        Task {
            let settled = await assessed(conclusive: false)
            if !isScanning, resultsDate == stopped { hosts = settled }
        }
    }

    /// Adds what the user recorded about a device.
    private func decorate(_ host: inout HostRecord) {
        if let favorite = favorites.first(where: { $0.ip == host.ip }) {
            host.isFavorite = true
            if !favorite.customName.isEmpty { host.customName = favorite.customName }
            if !favorite.notes.isEmpty { host.notes = favorite.notes }
            if host.macAddress == nil { host.macAddress = favorite.macAddress }
        }
        applyClassification(&host)
    }

    private func upsert(_ host: HostRecord) {
        var merged = host
        decorate(&merged)
        if let index = hosts.firstIndex(where: { $0.ip == merged.ip }) {
            hosts[index].merge(merged)
            applyClassification(&hosts[index])
        } else {
            hosts.append(merged)
        }
    }

    private func applyFavoritesOverlay() {
        let byIP = Dictionary(favorites.map { ($0.ip, $0) }, uniquingKeysWith: { _, last in last })
        for index in hosts.indices {
            // Custom names and notes exist only on favorites, so clearing them must clear the row.
            let favorite = byIP[hosts[index].ip]
            hosts[index].isFavorite = favorite != nil
            hosts[index].customName = favorite.flatMap { $0.customName.isEmpty ? nil : $0.customName }
            hosts[index].notes = favorite.flatMap { $0.notes.isEmpty ? nil : $0.notes }
            if hosts[index].macAddress == nil {
                hosts[index].macAddress = favorite?.macAddress
            }
        }
    }

    /// Favorites are listed from the start of a scan, waiting for their turn.
    private func favoriteSeeds() -> [HostRecord] {
        favorites.map { favorite in
            var record = HostRecord(
                ip: favorite.ip, status: .scanning, macAddress: favorite.macAddress, isFavorite: true,
                customName: favorite.customName, notes: favorite.notes, response: .pending
            )
            if preferences.lookupVendors {
                record.vendor = favorite.macAddress.flatMap(vendorDatabase.directory.vendor(forMAC:))
            }
            applyClassification(&record)
            return record
        }
    }

    private func startElapsed() {
        elapsed = 0
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let started = self.scanStartedAt else { return }
                self.elapsed = Date().timeIntervalSince(started)
            }
        }
    }

    private func stopElapsed() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }
}
