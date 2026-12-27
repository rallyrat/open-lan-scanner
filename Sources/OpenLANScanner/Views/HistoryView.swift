import OpenLANScannerCore
import SwiftUI

/// Compares two saved scans. Everything is read from local history.
@MainActor
struct HistoryView: View {
    let model: ScanSessionViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var firstID: UUID?
    @State private var secondID: UUID?

    /// The chosen scans in time order, whichever picker they came from.
    private var pair: (older: ScanSnapshot, newer: ScanSnapshot)? {
        guard firstID != secondID,
              let first = model.history.first(where: { $0.id == firstID }),
              let second = model.history.first(where: { $0.id == secondID }) else { return nil }
        return first.createdAt <= second.createdAt ? (first, second) : (second, first)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OLSTheme.contentInset) {
            Text("Compare Saved Scans").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if model.history.isEmpty {
                ContentUnavailableView(
                    "No saved scans", systemImage: "clock",
                    description: Text("Completed scans are saved on this Mac and appear here.")
                )
            } else {
                HStack(alignment: .top, spacing: OLSTheme.contentInset) {
                    scanPicker("Compare", selection: $firstID)
                    scanPicker("With", selection: $secondID)
                }
                Divider()
                if let pair {
                    ScrollView {
                        ComparisonView(
                            model: model,
                            pair: pair,
                            comparison: ScanHistory.compare(older: pair.older, newer: pair.newer)
                        )
                    }
                } else {
                    ContentUnavailableView(
                        model.history.count < 2 ? "Only one saved scan" : "Choose two different scans",
                        systemImage: "arrow.left.arrow.right",
                        description: Text(model.history.count < 2
                            ? "Complete another scan to compare it with this one."
                            : "The result appears here.")
                    )
                }
            }
            HStack {
                Text("Saved only on this Mac")
                    .font(.callout)
                    .foregroundStyle(OLSTheme.mutedText)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 480, idealHeight: 600)
        .onExitCommand { dismiss() }
        .onAppear {
            firstID = model.history.dropFirst().first?.id
            secondID = model.history.first?.id
        }
    }

    private func scanPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(title, selection: selection) {
                Text("Choose a scan").tag(UUID?.none)
                ForEach(model.history) { scan in
                    Text("\(scan.createdAt.formatted(date: .abbreviated, time: .shortened))  \(scan.targetExpression)")
                        .tag(Optional(scan.id))
                }
            }
            if let scan = model.history.first(where: { $0.id == selection.wrappedValue }) {
                Text("\(scan.onlineCount) responded of \(scan.probedCount) addresses")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(OLSTheme.mutedText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct ComparisonView: View {
    let model: ScanSessionViewModel
    let pair: (older: ScanSnapshot, newer: ScanSnapshot)
    let comparison: ScanComparison

    var body: some View {
        VStack(alignment: .leading, spacing: OLSTheme.contentInset) {
            VStack(alignment: .leading, spacing: 2) {
                scope("Earlier", pair.older)
                scope("Later", pair.newer)
            }
            ForEach(comparison.uncertainMatches, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(OLSTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !comparison.hasDifferences {
                Text(comparison.scope == .disjoint ? "Nothing can be compared." : "No differences among addresses both scans checked.")
            }
            section("Newly seen", comparison.newlyObserved) { row($0.ip, $0.label) }
            section(
                "No longer responding", comparison.previouslyObservedNoResponse,
                help: "These devices answered the earlier scan but not the later one. They may be asleep, filtered, or disconnected. A scan cannot tell which."
            ) { row($0.ip, $0.label) }
            section("Name changed", comparison.changedLabels) { row($0.ip, "\($0.before) → \($0.after)") }
            section(
                "Possibly moved to a new address", comparison.changedAddresses,
                help: "The same hardware address answered at a different IP. This is usually one device, but hardware addresses can be randomized or copied."
            ) { change in
                row(change.before.ip, "now \(change.after.ip.dotted)" + (change.after.label.map { " (\($0))" } ?? ""))
            }
            section(
                "Possibly a different device", comparison.identityConflicts,
                help: "The IP address answered both times with a different hardware address, so names and services are not compared."
            ) { conflict in
                row(conflict.after.ip, "\(conflict.before.macAddress ?? "") → \(conflict.after.macAddress ?? "")")
            }
            section("Services changed", comparison.changedServices) { row($0.ip, "\(names($0.before)) → \(names($0.after))") }
            section(
                "Not checked by both scans", comparison.outsideSharedRange,
                help: "These addresses were outside one of the two ranges, so no change can be concluded."
            ) { row($0.ip, $0.label) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scope(_ title: String, _ scan: ScanSnapshot) -> some View {
        Text("\(title): \(scan.createdAt.formatted(date: .abbreviated, time: .standard)), \(scan.targetExpression)")
            .monospacedDigit()
            .foregroundStyle(OLSTheme.mutedText)
            .textSelection(.enabled)
    }

    private func names(_ services: [DiscoveredService]) -> String {
        services.isEmpty ? "none" : services.map { $0.name.uppercased() }.joined(separator: ", ")
    }

    private func row(_ ip: IPv4Address, _ text: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OLSTheme.relatedGap) {
            Text(ip.dotted).monospacedDigit().frame(width: 120, alignment: .leading)
            if model.iconAppearance.showLogos { logo(ip) }
            Text(text ?? "No name").foregroundStyle(text == nil ? OLSTheme.mutedText : OLSTheme.text)
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }

    /// Manufacturer of whichever scan recorded a hardware address, looked up locally.
    private func logo(_ ip: IPv4Address) -> some View {
        let mac = [pair.newer, pair.older].lazy
            .compactMap { scan in scan.hosts.first { $0.ip == ip }?.macAddress }.first
        let vendor = mac.flatMap(model.vendorDatabase.directory.vendor(forMAC:))
        return ZStack {
            Color.clear
            if let mark = VendorMark(vendor: vendor, macAddress: mac) {
                VendorMarkView(mark: mark, appearance: model.iconAppearance)
                    .help(VendorName.label(vendor: vendor, macAddress: mac) ?? "")
            }
        }
        .frame(width: 26, height: 16)
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
    }

    @ViewBuilder
    private func section<Item: Hashable, Row: View>(
        _ title: String, _ items: [Item], help: String? = nil, @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(title) (\(items.count))").font(.headline).accessibilityAddTraits(.isHeader)
                    if let help { ContextHelp(title: title, text: help) }
                }
                ForEach(items, id: \.self) { row($0) }
            }
        }
    }
}
