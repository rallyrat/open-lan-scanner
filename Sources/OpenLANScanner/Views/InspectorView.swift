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
                        actions(host)
                        details(host)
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
            Text("\(hosts.filter { $0.status == .online }.count) responded").foregroundStyle(OLSTheme.mutedText)
            Button("Copy IP Addresses") { model.copySelectedIPs() }
            Button("Copy Rows") { model.copySelectedRows() }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(OLSTheme.contentInset)
    }

    private func header(_ host: HostRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(host.displayName)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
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
            Label(host.status.displayLabel, systemImage: OLSTheme.statusSymbol(host.status))
                .font(.callout.weight(.medium))
                .foregroundStyle(host.status == .online ? OLSTheme.success : OLSTheme.mutedText)
        }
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
            detail("Vendor", host.vendor)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(host.isFavorite ? "Edit Favorite" : "Add Favorite").font(.title3.weight(.semibold))
                Text(host.ip.dotted).monospacedDigit().foregroundStyle(OLSTheme.mutedText)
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
