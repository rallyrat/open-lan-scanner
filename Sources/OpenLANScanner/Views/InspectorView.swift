import OpenLANScannerCore
import SwiftUI

@MainActor
struct InspectorView: View {
    let model: ScanSessionViewModel
    @State private var showEvidence = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if model.selectedHosts.count > 1 {
                multipleSelection(model.selectedHosts)
            } else if let host = model.selectedHost {
                ScrollView {
                    VStack(alignment: .leading, spacing: OLSTheme.inspectorSectionGap) {
                        header(host)
                        status(host)
                        actions(host)
                        manufacturer(host)
                        details(host)
                        deviceType(host)
                        favorite(host)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(OLSTheme.contentInset)
                }
                .id(host.id)
            } else {
                Text("Select a device to see its details")
                    .foregroundStyle(OLSTheme.mutedText)
                    .multilineTextAlignment(.center)
                    .padding(OLSTheme.contentInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(
            minWidth: OLSTheme.inspectorMinWidth,
            idealWidth: OLSTheme.inspectorIdealWidth,
            maxWidth: OLSTheme.inspectorMaxWidth,
            maxHeight: .infinity
        )
        .background(OLSTheme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private func multipleSelection(_ hosts: [HostRecord]) -> some View {
        VStack(alignment: .leading, spacing: OLSTheme.relatedGap) {
            Text("\(hosts.count) devices selected").font(.title3.weight(.semibold))
            Text("\(hosts.filter { $0.response == .responded }.count) responded").foregroundStyle(OLSTheme.mutedText)
            Button("Copy IP Addresses") { model.copySelectedIPs() }
            Button("Copy Rows") { model.copySelectedRows() }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(OLSTheme.contentInset)
    }

    private func header(_ host: HostRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if model.iconAppearance.showDeviceTypes {
                    Image(systemName: host.categorySymbol)
                        .font(.title3)
                        .foregroundStyle(OLSTheme.accent)
                        .help(host.categoryAssessment.category.label)
                        .accessibilityLabel(host.categoryAssessment.category.label)
                }
                Text(host.displayName)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 4) {
                Text(host.ip.dotted)
                    .font(.title3)
                    .monospacedDigit()
                    .textSelection(.enabled)
                Button { model.copyIP(of: host) } label: {
                    Label("Copy IP address", systemImage: "doc.on.doc").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Copy IP address")
            }
        }
    }

    /// Status, why, and how old the evidence is.
    private func status(_ host: HostRecord) -> some View {
        // Redrawn now and then, so "5 minutes ago" stays true while the window is open.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Label(host.status.displayLabel, systemImage: OLSTheme.statusSymbol(host.status))
                    .font(.headline)
                    .foregroundStyle(OLSTheme.statusColor(host.status))
                if let explanation = host.statusExplanation {
                    Text(explanation).fixedSize(horizontal: false, vertical: true)
                }
                if let date = model.resultsDate {
                    let isCurrent = context.date.timeIntervalSince(date) < HostRecord.currentInterval
                    Text(isCurrent ? "As of \(date.formatted(date: .omitted, time: .shortened))"
                        : "This is how things were \(age(date, context.date)). Scan again for the current status.")
                        .foregroundStyle(isCurrent ? OLSTheme.mutedText : OLSTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    timeRow("Last response", host.lastResponse, context.date)
                    timeRow("Last seen", host.lastSeen, context.date)
                }
                .padding(.top, 4)
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timeRow(_ title: String, _ date: Date?, _ now: Date) -> some View {
        GridRow {
            Text(title).foregroundStyle(OLSTheme.mutedText)
            Text(date.map { age($0, now) } ?? "Not recorded")
                .help(date?.formatted(date: .abbreviated, time: .standard) ?? "")
        }
    }

    private func age(_ date: Date, _ now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }

    @ViewBuilder
    private func manufacturer(_ host: HostRecord) -> some View {
        if let mark = VendorMark(host), let label = host.vendorLabel {
            VStack(alignment: .leading, spacing: OLSTheme.relatedGap) {
                sectionTitle("Manufacturer")
                HStack(spacing: OLSTheme.relatedGap) {
                    if model.iconAppearance.showLogos {
                        VendorMarkView(mark: mark, size: NSSize(width: 64, height: 44), appearance: model.iconAppearance)
                            .padding(8)
                            .background(OLSTheme.background, in: RoundedRectangle(cornerRadius: 10))
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(OLSTheme.border) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.title3.weight(.medium))
                        if let official = host.vendor, official != label, official != "Private" {
                            Text("Registered as \(official)").font(.callout).foregroundStyle(OLSTheme.mutedText)
                        }
                    }
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Text(vendorSource(host))
                    .font(.callout)
                    .foregroundStyle(OLSTheme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func vendorSource(_ host: HostRecord) -> String {
        guard host.vendor != nil, host.vendor != "Private" else {
            return VendorName.explanation(vendor: host.vendor, macAddress: host.macAddress) ?? ""
        }
        let prefix = host.macAddress.flatMap(model.vendorDatabase.directory.database.matchedPrefix(forMAC:))
        return (prefix.map { "IEEE lists MAC addresses starting with \($0) under this name." }
            ?? "From the IEEE listing for this MAC address.")
            + " It names the maker of the network adapter, which may differ from the maker of the device."
    }

    private func deviceType(_ host: HostRecord) -> some View {
        let assessment = host.categoryAssessment
        return VStack(alignment: .leading, spacing: OLSTheme.controlGap) {
            sectionTitle("Device type")
            Picker("Type", selection: Binding(
                get: { host.classification?.category },
                set: { choice in
                    model.setClassification(choice.map { DeviceClassification(category: $0) }, for: host)
                }
            )) {
                Text("Automatic").tag(DeviceCategory?.none)
                Divider()
                ForEach(DeviceCategory.allCases) { Label($0.label, systemImage: $0.symbol).tag(Optional($0)) }
            }
            if let classification = host.classification {
                Picker("Icon", selection: Binding(
                    get: { classification.icon ?? classification.category },
                    set: { model.setClassification(DeviceClassification(category: classification.category, icon: $0), for: host) }
                )) {
                    ForEach(DeviceCategory.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
            }
            Text(host.classification == nil && assessment.category != .unknown
                ? "\(assessment.category.label). \(assessment.reason)" : assessment.reason)
                .font(.callout)
                .foregroundStyle(OLSTheme.mutedText)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Pop-up buttons keep their old drawing when the appearance changes live.
        .id(colorScheme)
    }

    @ViewBuilder
    private func actions(_ host: HostRecord) -> some View {
        let suggested = Array(DeviceCommand.suggested(for: host).prefix(2))
        VStack(alignment: .leading, spacing: OLSTheme.controlGap) {
            ForEach(suggested) { command in
                Button { model.perform(command, on: host) } label: {
                    Label(command.title, systemImage: command.symbol).frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: OLSTheme.controlGap) {
                Menu("More Actions") {
                    ForEach(DeviceCommand.connections.filter { !suggested.contains($0) }) { button($0, host) }
                    Divider()
                    ForEach(DeviceCommand.tools) { button($0, host) }
                }
                .menuStyle(.button)
                // Stretched pop-up buttons keep their old drawing when the appearance changes live.
                .id(colorScheme)
                ContextHelp(
                    title: "Suggested actions",
                    text: "Buttons match services that answered this scan. Everything else is in More Actions and may still work, because a service can be running without being detected."
                )
            }
        }
        .controlSize(.large)
    }

    private func button(_ command: DeviceCommand, _ host: HostRecord) -> some View {
        Button { model.perform(command, on: host) } label: { Label(command.title, systemImage: command.symbol) }
            .disabled(!command.isAvailable(for: host))
    }

    private func details(_ host: HostRecord) -> some View {
        VStack(alignment: .leading, spacing: OLSTheme.relatedGap) {
            sectionTitle("Details")
            detail("Hostname", host.hostname)
            detail("MAC address", host.macAddress)
            detail(
                "Services",
                host.services.isEmpty ? nil
                    : host.services.map { "\($0.name.uppercased()) (\(String($0.port)))" }.joined(separator: ", "),
                missing: "None detected"
            )
            detail("Response time", host.responseTimeMs == nil ? nil : host.responseSummary, missing: "No response")
            DisclosureGroup("How this device was found", isExpanded: $showEvidence) {
                VStack(alignment: .leading, spacing: 4) {
                    if host.evidence.isEmpty {
                        Text("Nothing answered in this scan.")
                    }
                    ForEach(Array(host.evidence.enumerated()), id: \.offset) { _, item in
                        Text(item.displaySummary).textSelection(.enabled)
                    }
                }
                .font(.callout)
                .foregroundStyle(OLSTheme.mutedText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
    }

    private func favorite(_ host: HostRecord) -> some View {
        VStack(alignment: .leading, spacing: OLSTheme.controlGap) {
            sectionTitle("Favorite")
            if host.isFavorite {
                if let notes = host.notes, !notes.isEmpty {
                    Text(notes)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No notes").foregroundStyle(OLSTheme.mutedText)
                }
                Button("Edit…") { model.favoriteBeingEdited = host }
                    .accessibilityLabel("Edit favorite name and notes")
            } else {
                Text("Keep this device in every scan, with a name and notes.")
                    .foregroundStyle(OLSTheme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.favoriteBeingEdited = host } label: { Label("Add to Favorites…", systemImage: "star") }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func detail(_ title: String, _ value: String?, missing: String = "Not available") -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.callout).foregroundStyle(OLSTheme.mutedText)
            Text(value ?? missing)
                .monospacedDigit()
                .foregroundStyle(value == nil ? OLSTheme.mutedText : OLSTheme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Explicit Save and Cancel, tied to one device so a changing scan cannot redirect the edit.
@MainActor
struct FavoriteEditor: View {
    let model: ScanSessionViewModel
    let host: HostRecord
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var notes: String

    init(model: ScanSessionViewModel, host: HostRecord) {
        self.model = model
        self.host = host
        _name = State(initialValue: host.customName ?? "")
        _notes = State(initialValue: host.notes ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OLSTheme.contentInset) {
            HStack(spacing: OLSTheme.relatedGap) {
                if model.iconAppearance.showLogos, let mark = VendorMark(host) {
                    VendorMarkView(mark: mark, size: NSSize(width: 44, height: 32), appearance: model.iconAppearance)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.isFavorite ? "Edit Favorite" : "Add Favorite").font(.title3.weight(.semibold))
                    Text([host.ip.dotted, host.vendorLabel].compactMap { $0 }.joined(separator: ", "))
                        .monospacedDigit()
                        .foregroundStyle(OLSTheme.mutedText)
                }
            }
            Form {
                TextField("Name", text: $name, prompt: Text(HostNaming.cleaned(host.hostname) ?? "Optional"))
                TextField("Notes", text: $notes, prompt: Text("Optional"), axis: .vertical)
                    .lineLimit(4...8)
            }
            HStack {
                if host.isFavorite {
                    Button("Remove from Favorites", role: .destructive) {
                        model.toggleFavorite(host)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.updateFavoriteMetadata(
                        for: host.ip,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
