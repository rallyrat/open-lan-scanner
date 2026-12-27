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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: OLSTheme.controlGap) {
            HStack(spacing: OLSTheme.controlGap) {
                statusPicker
                Menu {
                    FilterChoices(model: model)
                } label: {
                    Label("Filter", systemImage: model.filter.criteria.isEmpty
                        ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .labelStyle(.titleAndIcon)
                }
                .menuStyle(.button)
                .fixedSize()
                .help("Filter by response, favorite, vendor, type, hostname, or MAC address")
                .accessibilityValue(model.filter.accessibilityDescription)

                Spacer(minLength: OLSTheme.controlGap)

                SearchField(
                    text: $model.filter.searchText,
                    prompt: "Name, IP, MAC, vendor",
                    accessibilityLabel: "Search results",
                    focusRequests: model.searchFocusRequests,
                    suggestions: { query in vendorSuggestions(query) },
                    onChooseSuggestion: { model.filter.searchText = ""; model.filter.vendor = $0 }
                )
                .frame(minWidth: 130, idealWidth: 210, maxWidth: 230)
                .help("Search name, IP, MAC, vendor, or service (⌘F)")
            }
            if model.filter.isActive { activeFilters }
        }
        .padding(.horizontal, OLSTheme.contentInset)
        .padding(.bottom, 10)
    }

    private var statusPicker: some View {
        Picker("Status", selection: $model.filter.status) {
            Text("All \(model.counts.total)").tag(HostReachability?.none)
            ForEach([HostReachability.online, .offline, .unknown], id: \.self) { status in
                Text("\(status.displayLabel) \(model.counts.count(status))").tag(Optional(status))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        // Keeps its old color when the appearance changes live, like the pop-up buttons above.
        .id(colorScheme)
        .fixedSize()
        .help("Show devices by status")
        .accessibilityLabel("Show devices by status")
    }

    /// What is narrowing the list, each part removable on its own.
    private var activeFilters: some View {
        HStack(spacing: OLSTheme.controlGap) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(model.filter.criteria) { criterion in
                        Button { model.filter = criterion.remaining } label: {
                            HStack(spacing: 4) {
                                Text(criterion.label)
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                            }
                            .font(.callout)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(OLSTheme.accent.opacity(0.14), in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(OLSTheme.accent)
                        .help("Remove this filter")
                        .accessibilityLabel("Remove filter: \(criterion.label)")
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: 24)

            Text("Showing \(model.filteredHosts.count.formatted()) of \(model.counts.total.formatted()) devices")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(OLSTheme.mutedText)
                .fixedSize()
            Button("Clear All Filters") { model.clearFilters() }
                .fixedSize()
                .help("Show every device and clear the search (⇧⌘K)")
        }
    }

    private func vendorSuggestions(_ query: String) -> [SearchField.Suggestion] {
        guard query.count >= 2 else { return [] }
        return model.counts.vendors
            .filter { $0.value.localizedCaseInsensitiveContains(query) }
            .prefix(6)
            .map { vendor in
                SearchField.Suggestion(
                    title: vendor.value, detail: vendor.count == 1 ? "1 device" : "\(vendor.count) devices",
                    image: model.iconAppearance.showLogos
                        ? VendorMark(label: vendor.value).image(fitting: NSSize(width: 26, height: 16), appearance: model.iconAppearance) : nil
                )
            }
    }
}

/// Every filter except status, with counts. Shared by the results bar and the View menu.
@MainActor
struct FilterChoices: View {
    @Bindable var model: ScanSessionViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let counts = model.counts
        choice("Responded", counts.responded, \.responded, true)
        choice("No Response", counts.total - counts.responded, \.responded, false)
        Toggle("Favorites (\(counts.favorites))", isOn: $model.filter.favoritesOnly)
        Divider()
        Menu("Vendor") {
            ForEach(counts.vendors) { vendor in
                Toggle(isOn: selection(\.vendor, vendor.value)) {
                    Label {
                        Text("\(vendor.value) (\(vendor.count))")
                    } icon: {
                        if model.iconAppearance.showLogos,
                           let image = VendorMark(label: vendor.value)
                            .image(fitting: NSSize(width: 18, height: 14), appearance: model.iconAppearance, dark: colorScheme == .dark) {
                            Image(nsImage: image)
                        }
                    }
                }
            }
        }
        .disabled(counts.vendors.isEmpty)
        Menu("Device Type") {
            ForEach(counts.categories) { category in
                Toggle(isOn: selection(\.category, category.value)) {
                    Label("\(category.value.label) (\(category.count))", systemImage: category.value.symbol)
                }
            }
        }
        .disabled(counts.categories.isEmpty)
        Divider()
        choice("With Hostname", counts.withHostname, \.hasHostname, true)
        choice("Without Hostname", counts.total - counts.withHostname, \.hasHostname, false)
        choice("Known MAC Address", counts.withMAC, \.hasMAC, true)
        choice("Unknown MAC Address", counts.total - counts.withMAC, \.hasMAC, false)
        Divider()
        Button("Clear All Filters") { model.clearFilters() }.disabled(!model.filter.isActive)
    }

    private func choice(_ title: String, _ count: Int, _ path: WritableKeyPath<HostFilter, Bool?>, _ value: Bool) -> some View {
        Toggle("\(title) (\(count))", isOn: selection(path, value))
    }

    /// On while the filter holds this value. Choosing it again removes the criterion.
    private func selection<Value: Equatable>(_ path: WritableKeyPath<HostFilter, Value?>, _ value: Value) -> Binding<Bool> {
        Binding(
            get: { model.filter[keyPath: path] == value },
            set: { model.filter[keyPath: path] = $0 ? value : nil }
        )
    }
}
