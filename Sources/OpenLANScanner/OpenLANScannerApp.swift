import AppKit
import OpenLANScannerCore
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
struct OpenLANScannerApp: App {
    // Demo launches get an isolated model. The person's own data is never opened, even briefly.
    @State private var model = DemoScreenshotLaunchOptions.isDemoUI
        ? DemoScreenshotCatalog.makeModel() : ScanSessionViewModel()
    @State private var updates = UpdateController(
        isEnabled: !DemoScreenshotLaunchOptions.isDemoUI || DemoScreenshotLaunchOptions.testsUpdates
    )
    @State private var didStartDemoExport = false

    var body: some Scene {
        WindowGroup("Open LAN Scanner") {
            ContentView(model: model)
                .frame(minWidth: OLSTheme.windowMinWidth, minHeight: OLSTheme.windowMinHeight)
                .tint(OLSTheme.accent)
                .onAppear {
                    updates.isScanning = { [model] in model.isScanning }
                    startDemoExportIfNeeded()
                }
                .onChange(of: model.isScanning) { _, scanning in if !scanning { updates.scanDidEnd() } }
        }
        .defaultSize(width: OLSTheme.windowDefaultWidth, height: OLSTheme.windowDefaultHeight)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.checkForUpdates() }.disabled(!updates.canCheck)
            }
            CommandGroup(after: .pasteboard) {
                Button("Copy IP Addresses") { model.copySelectedIPs() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.selectedHosts.isEmpty)
            }
            CommandGroup(after: .textEditing) {
                Button("Find in Results") { model.focusSearch() }
                    .keyboardShortcut("f", modifiers: .command)
            }
            CommandGroup(before: .toolbar) {
                Picker("Status", selection: $model.filter.status) {
                    Text("All Devices").tag(HostReachability?.none)
                    Text("Online").tag(Optional(HostReachability.online))
                    Text("Offline").tag(Optional(HostReachability.offline))
                    Text("Unknown").tag(Optional(HostReachability.unknown))
                }
                Menu("Filter") { FilterChoices(model: model) }
                Button("Clear All Filters") { model.clearFilters() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!model.filter.isActive)
                Divider()
                Menu("Columns") {
                    ForEach(ResultsTableLayout.Column.allCases, id: \.self) { column in
                        Toggle(column.title, isOn: Binding(
                            get: { model.tableLayout.isVisible(column) },
                            set: { model.tableLayout.setVisible(column, $0) }
                        ))
                        .disabled(!column.canHide)
                    }
                    Divider()
                    Button("Restore Default Columns") { model.tableLayout = .standard }
                }
                Toggle("Inspector", isOn: $model.showInspector)
                    .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
            }
            CommandMenu("Scan") {
                Button("Scan") { model.requestScan() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Stop") { model.stopScan() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isScanning)
                Divider()
                Button("Edit Range") { model.focusRange() }
                    .keyboardShortcut("l", modifiers: .command)
                RangeCommands(model: model)
                Divider()
                Button("Compare Saved Scans…") { model.showHistory = true }
                    .keyboardShortcut("y", modifiers: .command)
            }
            CommandMenu("Results") {
                Menu("Export CSV") {
                    Button("All Results…") { exportCSV(.allResults) }
                    Button("Visible Rows…") { exportCSV(.filteredResults) }
                    Button("Selected Rows…") { exportCSV(.selectedRows) }
                }
                Menu("Export JSON") {
                    Button("All Results…") { exportJSON(.allResults) }
                    Button("Visible Rows…") { exportJSON(.filteredResults) }
                    Button("Selected Rows…") { exportJSON(.selectedRows) }
                }
                Divider()
                Button("Export Favorites…") { exportFavorites() }
                Button("Import Favorites…") { importFavorites() }
            }
            CommandMenu("Device") {
                Button("Open") { if let host = model.selectedHost { model.openPreferred(host) } }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                ForEach(DeviceCommand.connections) { deviceButton($0) }
                Divider()
                ForEach(DeviceCommand.tools) { deviceButton($0) }
                Divider()
                Button(model.selectedHost?.isFavorite == true ? "Edit Favorite…" : "Add to Favorites…") {
                    model.favoriteBeingEdited = model.selectedHost
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(model.selectedHost == nil)
            }
        }
        Settings {
            PreferencesView(model: model, updates: updates)
        }
    }

    private func deviceButton(_ command: DeviceCommand) -> some View {
        Button(command.title) {
            if let host = model.selectedHost { model.perform(command, on: host) }
        }
        .disabled(model.selectedHost.map { !command.isAvailable(for: $0) } ?? true)
    }

    private func startDemoExportIfNeeded() {
        guard model.isDemo, !didStartDemoExport,
              let directory = DemoScreenshotLaunchOptions.exportDirectory else { return }
        didStartDemoExport = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task { await DemoScreenshotExporter(model: model, directory: directory).run() }
    }

    private func exportCSV(_ scope: ScanSessionViewModel.ExportScope) {
        let rows = model.hosts(for: scope)
        guard !rows.isEmpty else {
            model.errorMessage = "Nothing to export for that scope."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "open-lan-scanner-\(scopeFileLabel(scope)).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ResultExporter.csv(from: rows).write(to: url, atomically: true, encoding: .utf8)
            model.showAction("Exported \(rows.count) row(s) to \(url.lastPathComponent)")
        } catch {
            model.errorMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func exportJSON(_ scope: ScanSessionViewModel.ExportScope) {
        let rows = model.hosts(for: scope)
        guard !rows.isEmpty else {
            model.errorMessage = "Nothing to export for that scope."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "open-lan-scanner-\(scopeFileLabel(scope)).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try ResultExporter.json(from: rows)
            try data.write(to: url, options: .atomic)
            model.showAction("Exported \(rows.count) row(s) to \(url.lastPathComponent)")
        } catch {
            model.errorMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func scopeFileLabel(_ scope: ScanSessionViewModel.ExportScope) -> String {
        switch scope {
        case .allResults: return "all"
        case .filteredResults: return "filtered"
        case .selectedRows: return "selected"
        }
    }

    private func exportFavorites() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "open-lan-scanner-favorites.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try model.exportFavoritesJSON()
            try data.write(to: url, options: .atomic)
            model.showAction("Exported favorites to \(url.lastPathComponent)")
        } catch {
            model.errorMessage = "Favorites export failed: \(error.localizedDescription)"
        }
    }

    private func importFavorites() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            try model.importFavoritesJSON(data)
        } catch {
            model.errorMessage = "Favorites import failed: \(error.localizedDescription)"
        }
    }
}
