import OpenLANScannerCore
import SwiftUI

/// First row: which network and range will be scanned, and the button that does it.
@MainActor
struct ScanBar: View {
    @Bindable var model: ScanSessionViewModel
    @FocusState private var rangeFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: OLSTheme.controlGap) {
                interfacePicker
                rangeField
                rangeOptions
                scanStopButton
                Spacer(minLength: 0)
            }
            if let error = model.rangeError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(OLSTheme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Range problem: \(error)")
            }
        }
        .padding(.horizontal, OLSTheme.contentInset)
        .padding(.vertical, 10)
        .onChange(of: model.rangeFocusRequests) { _, _ in
            rangeFocused = true
            if let error = model.rangeError { AccessibilityNotification.Announcement(error).post() }
        }
    }

    private var interfacePicker: some View {
        Picker("Network interface", selection: $model.selectedInterfaceID) {
            if model.interfaces.isEmpty {
                Text("No network interface").tag(String?.none)
            } else {
                Text("All interfaces (\(model.interfaces.scannableCount))")
                    .tag(Optional(ScanSessionViewModel.allInterfacesID))
                Divider()
                ForEach(model.interfaces) { interface in
                    Text(interface.menuLabel).tag(Optional(interface.id))
                }
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        // Stretched pop-up buttons keep their old drawing when the appearance changes live.
        .id(colorScheme)
        .frame(minWidth: 150, idealWidth: 250, maxWidth: 270)
        .disabled(model.interfaces.isEmpty)
        .help("Network interface used for the scan")
        .onChange(of: model.selectedInterfaceID) { _, _ in
            model.suggestRangeForSelectedInterfaceIfAppropriate()
        }
    }

    private var rangeField: some View {
        TextField(
            "Range to scan",
            text: Binding(
                get: { model.rangeText },
                set: { model.rangeText = $0; model.markRangeEdited() }
            ),
            prompt: Text("192.168.1.0/24")
        )
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        .focused($rangeFocused)
        .overlay {
            if model.rangeError != nil {
                RoundedRectangle(cornerRadius: 6).strokeBorder(OLSTheme.error, lineWidth: 1.5)
            }
        }
        .frame(minWidth: 150, idealWidth: 280, maxWidth: 420)
        .help("One address, a range such as 192.168.1.1-254, or a subnet such as 192.168.1.0/24. Separate several with commas.")
        .accessibilityLabel("Range to scan")
        .accessibilityHint(model.rangeError ?? "Press Return to scan")
        .onSubmit { model.requestScan() }
    }

    private var rangeOptions: some View {
        Menu {
            RangeCommands(model: model)
        } label: {
            Label("Range options", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Range options")
        .accessibilityLabel("Range options")
    }

    @ViewBuilder
    private var scanStopButton: some View {
        if model.isScanning {
            Button { model.stopScan() } label: {
                Label("Stop", systemImage: "stop.fill").frame(minWidth: 60)
            }
            .help("Stop the scan (⌘.)")
        } else {
            Button { model.requestScan() } label: {
                Label("Scan", systemImage: "play.fill").frame(minWidth: 60)
            }
            .buttonStyle(.borderedProminent)
            .tint(OLSTheme.accentFill)
            .help("Scan this range (⌘R)")
        }
    }
}

/// Range helpers, shared by the scan bar and the Scan menu.
@MainActor
struct RangeCommands: View {
    let model: ScanSessionViewModel

    var body: some View {
        Button(model.scanAllInterfaces ? "Use All Interface Subnets" : "Use Interface Subnet") {
            model.applySelectedInterfaceSubnet()
        }
        Button("Expand to Whole /24") { model.applyClassC() }
        Divider()
        Button("Refresh Interfaces") { model.refreshInterfaces(selectPreferred: false) }
    }
}

/// Second row: which results are visible and why.
@MainActor
struct ResultsBar: View {
    @Bindable var model: ScanSessionViewModel
    let counts: ResultCounts

    var body: some View {
        HStack(spacing: OLSTheme.controlGap) {
            Menu {
                FilterToggles(model: model)
                Divider()
                Button("Clear Filters") { model.clearFilters() }
                    .disabled(!model.filter.isActive)
            } label: {
                Label(
                    model.filter.label,
                    systemImage: model.filter.isActive
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
                )
                .labelStyle(.titleAndIcon)
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Choose which devices are shown")
            .accessibilityLabel("Filter")
            .accessibilityValue(model.filter.accessibilityDescription)

            if model.filter.isActive {
                Button("Clear") { model.clearFilters() }
                    .help("Clear filters and search (⇧⌘K)")
                    .accessibilityLabel("Clear filters and search")
            }

            Text(counts.summary)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(OLSTheme.mutedText)
                .lineLimit(1)
                .help(counts.hidden > 0 ? "\(counts.hidden) hidden by filters or search" : "Nothing is hidden")

            Spacer(minLength: OLSTheme.controlGap)

            SearchField(
                text: $model.filter.searchText,
                prompt: "Name, IP, MAC, service",
                accessibilityLabel: "Search results",
                focusRequests: model.searchFocusRequests
            )
            .frame(minWidth: 130, idealWidth: 210, maxWidth: 230)
            .help("Search name, IP, MAC, vendor, or service (⌘F)")
        }
        .padding(.horizontal, OLSTheme.contentInset)
        .padding(.bottom, 10)
    }
}

/// Filter switches, shared by the results bar and the View menu.
@MainActor
struct FilterToggles: View {
    @Bindable var model: ScanSessionViewModel

    var body: some View {
        Toggle("Responded Only", isOn: $model.filter.respondedOnly)
        Toggle("Favorites Only", isOn: $model.filter.favoritesOnly)
    }
}
