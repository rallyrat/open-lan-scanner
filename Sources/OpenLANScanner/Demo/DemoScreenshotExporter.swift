import AppKit
import OpenLANScannerCore

private enum CaptureSize {
    static let minimum = NSSize(width: OLSTheme.windowMinWidth, height: OLSTheme.windowMinHeight)
    static let typical = NSSize(width: 1120, height: 640)
    static let wide = NSSize(width: 1760, height: 800)
}

/// Walks the demo model through its main states and writes a PNG of each.
/// The first three files keep their names because the README links to them.
@MainActor
struct DemoScreenshotExporter {
    let model: ScanSessionViewModel
    let directory: URL

    func run() async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await exportAll()
            try "ok\n".write(to: directory.appendingPathComponent("EXPORT_DONE"), atomically: true, encoding: .utf8)
        } catch {
            fputs("error: screenshot export failed: \(error.localizedDescription)\n", stderr)
        }
        NSApp.terminate(nil)
    }

    private func exportAll() async throws {
        try await shot("01-main-results") { $0.select(ip: "203.0.113.20") }
        try await shot("02-inspector-actions") { $0.select(ip: "203.0.113.42") }
        try await shot("03-favorites-dark", dark: true) {
            $0.filter.favoritesOnly = true
            $0.select(ip: "203.0.113.1")
        }
        try await shot("10-main-dark", dark: true) { $0.select(ip: "203.0.113.20") }
        try await shot("11-minimum", size: CaptureSize.minimum) { $0.select(ip: "203.0.113.20") }
        try await shot("12-minimum-dark", size: CaptureSize.minimum, dark: true) { $0.select(ip: "203.0.113.20") }
        try await shot("13-wide", size: CaptureSize.wide) { $0.select(ip: "203.0.113.20") }
        try await shot("14-wide-dark", size: CaptureSize.wide, dark: true) { $0.select(ip: "203.0.113.20") }
        try await shot("20-combined-filters", size: CaptureSize.minimum) {
            $0.filter = HostFilter(searchText: "nas", respondedOnly: true, favoritesOnly: true)
            $0.select(ip: "203.0.113.20")
        }
        try await shot("21-no-matches") { $0.filter = HostFilter(searchText: "zzz", favoritesOnly: true) }
        try await shot("22-invalid-range", size: CaptureSize.minimum) {
            $0.rangeText = "invalid"
            $0.requestScan()
        }
        try await shot("23-first-launch") { $0.loadDemoResults([], completed: false) }
        try await shot("24-no-response") { $0.loadDemoResults([]) }
        try await shot("25-no-interface") {
            $0.loadDemoResults([], completed: false)
            $0.interfaces = []
            $0.selectedInterfaceID = nil
        }
        try await shot("26-permission-denied") {
            $0.loadDemoResults([])
            $0.permissionWarning = ScanSessionViewModel.localNetworkDeniedMessage
        }
        try await shot("27-long-names") {
            $0.loadDemoResults(DemoScreenshotCatalog.longNameHosts())
            $0.select(ip: "203.0.113.20")
        }
        try await shot("28-multiple-selection") {
            $0.selectedHostIDs = ["203.0.113.1", "203.0.113.20", "203.0.113.42"]
            $0.selectedHostID = "203.0.113.20"
        }
        try await shot("29-scanning", settle: 0.8) { $0.requestScan() }
        model.stopScan()
        try await shot("30-history", sheet: true) { $0.showHistory = true }
        try await shot("31-history-dark", dark: true, sheet: true) { $0.showHistory = true }
        try await shot("32-edit-favorite", sheet: true) { $0.favoriteBeingEdited = $0.hosts[1] }
        try await settingsShots()
    }

    /// Opens the real Settings window from the app menu and clicks through its tabs.
    private func settingsShots() async throws {
        let before = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," })
        else { throw DemoWindowCapture.CaptureError.noWindow }
        menu.performActionForItem(at: index)
        try await Task.sleep(for: .seconds(0.8))
        guard let window = NSApp.windows.first(where: { $0.isVisible && !before.contains(ObjectIdentifier($0)) }),
              let tabs = window.toolbar?.items
        else { throw DemoWindowCapture.CaptureError.noWindow }
        defer { window.close() }
        for tab in tabs where tab.action != nil {
            guard let action = tab.action else { continue }
            NSApp.sendAction(action, to: tab.target, from: tab)
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                try await Task.sleep(for: .seconds(0.5))
                let name = "40-settings-\(tab.label.lowercased())\(dark ? "-dark" : "")"
                try DemoWindowCapture.capture(window, to: directory.appendingPathComponent("\(name).png"))
            }
        }
    }

    private func shot(
        _ name: String,
        size: NSSize = CaptureSize.typical,
        dark: Bool = false,
        settle: Double = 0.7,
        sheet: Bool = false,
        _ configure: (ScanSessionViewModel) -> Void
    ) async throws {
        reset()
        configure(model)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.contentView != nil })
        else { throw DemoWindowCapture.CaptureError.noWindow }
        window.setContentSize(size)
        try await Task.sleep(for: .seconds(settle))
        let target = sheet ? window.attachedSheet : window
        guard let target else { throw DemoWindowCapture.CaptureError.noWindow }
        try DemoWindowCapture.capture(target, to: directory.appendingPathComponent("\(name).png"))
        if sheet {
            model.showHistory = false
            model.favoriteBeingEdited = nil
            try await Task.sleep(for: .seconds(0.6))
        }
    }

    private func reset() {
        model.clearFilters()
        model.refreshInterfaces(selectPreferred: true)
        model.rangeText = "203.0.113.0/24"
        model.loadDemoResults(DemoScreenshotCatalog.hosts())
        model.selectedHostID = nil
        model.selectedHostIDs = []
    }
}
