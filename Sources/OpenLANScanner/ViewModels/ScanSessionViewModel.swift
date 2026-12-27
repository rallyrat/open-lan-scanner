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
    /// Current table filter. Changing it never alters the startup preference.
    var filter: HostFilter
    /// Startup preference: begin each launch with "Responded only".
    /// Uses the pre-0.2.0 filter key, so an existing choice carries over.
    var startWithRespondedOnly: Bool {
        didSet { defaults.set(startWithRespondedOnly, forKey: "ols.filter.onlineOnly") }
    }
    var hosts: [HostRecord] = []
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
    var vendorLookup: OUIVendorLookup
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
    /// Target of the running scan. The field stays editable, so history must not read it later.
    private(set) var activeTarget = ""
    /// True only for the mock-backed model created by `--demo-ui` / `OLS_DEMO_UI=1`.
    let isDemo: Bool

    init(
        engine: ScanEngine = ScanEngine(),
        interfaceEnumerator: InterfaceEnumerating = SystemInterfaceEnumerator(),
        favoritesStore: FavoritesStoring? = nil,
        preferencesStore: PreferencesStoring? = nil,
        historyStore: ScanHistoryStoring? = nil,
        defaults: UserDefaults = .standard,
        isDemo: Bool = false
    ) {
        self.engine = engine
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

        let respondedOnly = defaults.object(forKey: "ols.filter.onlineOnly") as? Bool ?? true
        startWithRespondedOnly = respondedOnly
        filter = HostFilter(respondedOnly: respondedOnly)
        let savedRetention = defaults.object(forKey: "ols.history.retention") as? Int ?? 50
        historyRetention = min(Self.maxHistoryRetention, max(5, savedRetention))
        compactTableDensity = defaults.bool(forKey: "ols.table.compact")
        tableLayout = ResultsTableLayout.load(from: defaults)
        sortColumn = defaults.string(forKey: "ols.sort.column") ?? "hostname"
        sortAscending = defaults.object(forKey: "ols.sort.ascending") as? Bool ?? true

        // Load OUI once (property no longer defaults to a second parse).
        vendorLookup = .loadDefault()
        refreshInterfaces(selectPreferred: true)
        reloadFavorites()
        reloadHistory()
    }

    static let maxHistoryRetention = 200
    static let localNetworkDeniedMessage =
        "Local Network access is off. Turn on Open LAN Scanner in System Settings → Privacy & Security → Local Network."

    var vendorDatasetDescription: String {
        let meta = vendorLookup.metadata
        let date = meta.importedAt?.formatted(date: .abbreviated, time: .omitted) ?? "bundled"
        return "\(meta.source) · \(meta.entryCount) assignments · \(meta.format) · \(date)"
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
        return filter.apply(to: hosts.filter { ids.contains($0.id) })
    }

    /// Combined subnet expression for all up, non-loopback interfaces.
    var allInterfacesScanExpression: String {
        interfaces.combinedScanExpression(includeVPN: true)
    }

    var filteredHosts: [HostRecord] { filter.apply(to: hosts) }

    /// Show every row. Used by the toolbar, menu command, and empty state alike.
    func clearFilters() {
        filter = .showAll
    }

    func focusSearch() { searchFocusRequests += 1 }
    func focusRange() { rangeFocusRequests += 1 }

    var emptyState: EmptyStateKind {
        if isScanning { return .scanning }
        let responded = hosts.contains { $0.status == .online }
        if hasCompletedScan, !responded, permissionWarning != nil { return .permissionDenied }
        if !hosts.isEmpty {
            guard filteredHosts.isEmpty else { return .idleWithResults }
            let onlyHidesSilentRows = !responded && filter == HostFilter(respondedOnly: true)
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
        let responded = records.filter { $0.status == .online }.count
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
                host.vendor ?? "",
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
            return hosts
        case .filteredResults:
            return filteredHosts
        case .selectedRows:
            return selectedHosts
        }
    }

    func importOUIDataset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Import an IEEE MA-L CSV or compact Assignment,Organization CSV. Previous valid data is kept if import fails."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            vendorLookup = try OUIVendorLookup.importCSV(from: url)
            showAction("Imported \(vendorLookup.metadata.entryCount) OUI assignments from \(url.lastPathComponent)")
        } catch {
            errorMessage = "OUI import failed (previous data kept): \(error.localizedDescription)"
        }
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
            preferencesSummary: preferencesSummaryLine(),
            hosts: hosts.map(ScanHostSnapshot.init(from:))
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
        hosts.removeAll()
        applyFavoritesAsSeeds()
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
            interfaceNote: note
        )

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

    private func upsert(_ host: HostRecord) {
        var merged = host
        if let favorite = favorites.first(where: { $0.ip == host.ip }) {
            merged.isFavorite = true
            merged.customName = favorite.customName.isEmpty ? merged.customName : favorite.customName
            merged.notes = favorite.notes.isEmpty ? merged.notes : favorite.notes
            if merged.macAddress == nil {
                merged.macAddress = favorite.macAddress
            }
        }
        if let index = hosts.firstIndex(where: { $0.ip == merged.ip }) {
            hosts[index].merge(merged)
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

    private func applyFavoritesAsSeeds() {
        for favorite in favorites {
            var record = HostRecord(
                ip: favorite.ip,
                status: .unknown,
                macAddress: favorite.macAddress,
                isFavorite: true,
                customName: favorite.customName,
                notes: favorite.notes
            )
            if let vendorMac = favorite.macAddress {
                record.vendor = vendorLookup.vendor(forMAC: vendorMac)
            }
            hosts.append(record)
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
