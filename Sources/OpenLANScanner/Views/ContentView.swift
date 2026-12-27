import AppKit
import OpenLANScannerCore
import SwiftUI

@MainActor
struct ContentView: View {
    @Bindable var model: ScanSessionViewModel

    var body: some View {
        let visible = model.filteredHosts
        VStack(spacing: 0) {
            ScanBar(model: model)
            ResultsBar(model: model)
            // The empty state already explains a fully blocked scan.
            if let warning = model.permissionWarning, model.emptyState != .permissionDenied {
                permissionBanner(warning)
            }
            Divider()
            HSplitView {
                resultsPane(visible)
                    .frame(minWidth: 460, maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
                    .layoutPriority(1)
                if model.showInspector {
                    InspectorView(model: model)
                }
            }
            Divider()
            statusBar
        }
        .background(OLSTheme.background)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.showHistory = true } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .help("Compare saved scans (⌘Y)")
                Toggle(isOn: $model.showInspector) {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help(model.showInspector ? "Hide the inspector (⌥⌘I)" : "Show the inspector (⌥⌘I)")
            }
        }
        .alert("Scan \(model.pendingAddressCount.formatted()) addresses?", isPresented: $model.showLargeRangeConfirm) {
            Button("Cancel", role: .cancel) { model.focusRange() }
            Button("Scan") { model.confirmLargeRangeScan() }
        } message: {
            Text("A range this large can take a while and adds traffic to the network.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(isPresented: $model.showHistory) { HistoryView(model: model) }
        .sheet(item: $model.favoriteBeingEdited) { FavoriteEditor(model: model, host: $0) }
        .onAppear { model.refreshInterfaces(selectPreferred: model.selectedInterfaceID == nil) }
        .onChange(of: model.isScanning) { _, scanning in
            AccessibilityNotification.Announcement(scanning ? "Scan started" : model.statusMessage).post()
        }
    }

    private var subtitle: String {
        if model.isDemo { return "Demo data" }
        return model.activeTarget.isEmpty ? "" : "Results for \(model.activeTarget)"
    }

    private func permissionBanner(_ warning: String) -> some View {
        HStack(spacing: OLSTheme.controlGap) {
            Label(warning, systemImage: "lock.shield.fill")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open System Settings", action: openPrivacySettings)
            Button("Dismiss") { model.permissionWarning = nil }
        }
        .padding(.horizontal, OLSTheme.contentInset)
        .padding(.vertical, OLSTheme.controlGap)
        .background(OLSTheme.warning.opacity(0.15))
    }

    @ViewBuilder
    private func resultsPane(_ visible: [HostRecord]) -> some View {
        if visible.isEmpty {
            EmptyResultsView(model: model, openPrivacySettings: openPrivacySettings)
        } else {
            ResultsTableView(hosts: visible, model: model)
        }
    }

    private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }

    private var statusBar: some View {
        HStack(spacing: OLSTheme.relatedGap) {
            Text(model.actionBanner ?? model.statusMessage)
                .lineLimit(1)
                .help(model.actionBanner ?? model.statusMessage)
            Spacer(minLength: OLSTheme.controlGap)
            if model.isScanning {
                ProgressView(value: model.progress.fraction)
                    .frame(width: 120)
                    .accessibilityLabel("Scan progress")
                Text("\(model.progress.completed) of \(model.progress.total)")
            }
            if model.isScanning || model.elapsed > 0 {
                Text(elapsedLabel).accessibilityLabel("Elapsed time \(elapsedLabel)")
            }
            if model.counts.total > 0 {
                Divider().frame(height: 14)
                Text(model.counts.summary)
                    .fixedSize()
                    .accessibilityLabel(model.counts.summary.replacingOccurrences(of: " •", with: ","))
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(OLSTheme.mutedText)
        .padding(.horizontal, OLSTheme.contentInset)
        .padding(.vertical, 6)
        .background(OLSTheme.surface)
        // A confirmation gives way to the scan status after a few seconds.
        .task(id: model.actionBanner) {
            guard let message = model.actionBanner else { return }
            AccessibilityNotification.Announcement(message).post()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { model.actionBanner = nil }
        }
    }

    private var elapsedLabel: String {
        String(format: "%d:%04.1f", Int(model.elapsed) / 60, model.elapsed.truncatingRemainder(dividingBy: 60))
    }
}

/// Explains why the table is empty and offers one clear next step.
@MainActor
struct EmptyResultsView: View {
    let model: ScanSessionViewModel
    let openPrivacySettings: () -> Void

    private struct Action {
        var title: String
        var run: () -> Void

        init(_ title: String, _ run: @escaping () -> Void) {
            self.title = title
            self.run = run
        }
    }

    private struct Message {
        var icon: String
        var title: String
        var message: String
        var primary: Action?
        var secondary: Action?
        var help: String?
    }

    var body: some View {
        let content = currentContent
        VStack(spacing: OLSTheme.relatedGap) {
            Image(systemName: content.icon)
                .font(.system(size: 34))
                .foregroundStyle(OLSTheme.accent)
                .accessibilityHidden(true)
            Text(content.title).font(.title2.weight(.semibold))
            Text(content.message)
                .foregroundStyle(OLSTheme.mutedText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
            HStack(spacing: OLSTheme.controlGap) {
                if let secondary = content.secondary {
                    Button(secondary.title, action: secondary.run)
                }
                if let primary = content.primary {
                    Button(primary.title, action: primary.run)
                        .buttonStyle(.borderedProminent)
                        .tint(OLSTheme.accentFill)
                }
                if let help = content.help {
                    ContextHelp(title: "What counts as a response", text: help)
                }
            }
            .padding(.top, 4)
        }
        .padding(OLSTheme.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OLSTheme.surface)
    }

    private static let responseHelp = """
        A device counts as responding when a TCP port opens or refuses a connection, or when it answers a ping \
        or Bonjour query. Firewalls, sleep, and guest networks can keep a working device silent.
        """

    /// Names the filter when only one is active, because "No offline devices" is an answer in itself.
    private var noMatchTitle: String {
        let filter = model.filter
        guard filter.trimmedQuery.isEmpty, filter.criteria.count == 1 else { return "No matching devices" }
        if let status = filter.status { return "No \(status.displayLabel.lowercased()) devices" }
        if filter.favoritesOnly { return "No favorites in these results" }
        if let responded = filter.responded { return responded ? "No devices responded" : "Every device responded" }
        return "No matching devices"
    }

    private var currentContent: Message {
        switch model.emptyState {
        case .firstLaunch:
            return Message(
                icon: "dot.radiowaves.left.and.right",
                title: "Find devices on your network",
                message: "Check the interface and range above, then scan.",
                primary: Action("Scan \(model.rangeText.count < 34 ? model.rangeText : "This Range")", model.requestScan),
                help: Self.responseHelp
            )
        case .noInterface:
            return Message(
                icon: "cable.connector.slash",
                title: "No network connection",
                message: "Connect to Wi‑Fi or Ethernet, then check again.",
                primary: Action("Check Again", { model.refreshInterfaces(selectPreferred: true) })
            )
        case .ipv6Only:
            return Message(
                icon: "network.slash",
                title: "This network uses IPv6 only",
                message: "Open LAN Scanner finds devices by IPv4 address. Connect to a network that provides IPv4, then check again.",
                primary: Action("Check Again", { model.refreshInterfaces(selectPreferred: true) })
            )
        case .scanning:
            return Message(
                icon: "dot.radiowaves.left.and.right",
                title: "Scanning \(model.progress.total.formatted()) addresses",
                message: model.filter.isActive && !model.hosts.isEmpty
                    ? "Devices found so far are hidden by the current filter."
                    : "Devices appear here as they respond."
            )
        case .stopped:
            return Message(
                icon: "stop.circle",
                title: "Scan stopped",
                message: "Nothing had responded yet.",
                primary: Action("Scan Again", model.requestScan)
            )
        case .permissionDenied:
            return Message(
                icon: "lock.shield",
                title: "Local Network access is off",
                message: "macOS is blocking the scan. Allow Open LAN Scanner, then scan again.",
                primary: Action("Open System Settings", openPrivacySettings),
                secondary: Action("Scan Again", model.requestScan)
            )
        case .noDevices:
            return Message(
                icon: "wifi.exclamationmark",
                title: "No devices responded",
                message: "Devices may still be there. Check that the interface and range match your network.",
                primary: Action("Scan Again", model.requestScan),
                secondary: model.filter.isActive && !model.hosts.isEmpty ? Action("Show All Devices", model.clearFilters) : nil,
                help: Self.responseHelp
            )
        case .noFilterMatches, .idleWithResults:
            let count = model.hosts.count
            return Message(
                icon: "line.3.horizontal.decrease.circle",
                title: noMatchTitle,
                message: model.filter.searchesForIPv6 ? "Results are listed by IPv4 address. Search by name, IPv4, or MAC address."
                    : count == 1 ? "1 device is hidden by filters or search."
                    : "\(count.formatted()) devices are hidden by filters or search.",
                primary: Action("Clear All Filters", model.clearFilters)
            )
        }
    }
}
