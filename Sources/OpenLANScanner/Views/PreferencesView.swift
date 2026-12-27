import OpenLANScannerCore
import SwiftUI

@MainActor
struct PreferencesView: View {
    @Bindable var model: ScanSessionViewModel
    @State private var confirmClearHistory = false

    var body: some View {
        TabView {
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
            dataTab.tabItem { Label("Data", systemImage: "externaldrive") }
            advancedTab.tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 520, height: 460)
        // Settings apply as they change, so closing the window never loses an edit.
        .onChange(of: model.preferences) { _, _ in model.savePreferences() }
        .alert("Clear scan history?", isPresented: $confirmClearHistory) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("This removes saved scans from this Mac. Favorites and settings are kept.")
        }
    }

    private var generalTab: some View {
        Form {
            Section("Results") {
                Toggle("Start with “Responded only”", isOn: $model.startWithRespondedOnly)
                Toggle("Compact rows", isOn: $model.compactTableDensity)
                LabeledContent("Columns") {
                    Text("Use View > Columns, or right-click the table header")
                }
            }
            Section("Look up for each device") {
                Toggle("Hostname", isOn: $model.preferences.resolveHostnames)
                Toggle("MAC address", isOn: $model.preferences.lookupNeighbors)
                Toggle("Vendor", isOn: $model.preferences.lookupVendors)
                    .disabled(!model.preferences.lookupNeighbors)
            }
        }
        .formStyle(.grouped)
    }

    private var dataTab: some View {
        Form {
            Section("Vendor database") {
                Text(model.vendorDatasetDescription)
                    .font(.caption)
                    .foregroundStyle(OLSTheme.mutedText)
                Button("Import IEEE / OUI CSV…") { model.importOUIDataset() }
            }
            Section("Saved scans") {
                HStack {
                    Text("Keep recent scans")
                    Spacer()
                    TextField(
                        "",
                        value: Binding(
                            get: { model.historyRetention },
                            set: { model.historyRetention = min(200, max(5, $0)) }
                        ),
                        format: .number.grouping(.never)
                    )
                    .frame(width: 56)
                    .textFieldStyle(.roundedBorder)
                    Stepper("", value: $model.historyRetention, in: 5...200)
                        .labelsHidden()
                }
                Button("Clear History…", role: .destructive) {
                    confirmClearHistory = true
                }
            }
        }
        .formStyle(.grouped)
    }

    private var advancedTab: some View {
        Form {
            Section {
                Toggle("Ping (ICMP echo)", isOn: $model.preferences.attemptICMP)
                Toggle("Bonjour", isOn: $model.preferences.browseBonjour)
                ForEach($model.preferences.discoveryProbes) { $probe in
                    Toggle("TCP port \(portLabel(probe.port))", isOn: $probe.enabled)
                }
            } header: {
                Text("Find devices with")
            } footer: {
                footer("A device is found when any of these answers. A refused TCP connection counts as an answer.")
            }
            Section {
                ForEach($model.preferences.services) { $service in
                    Toggle("\(service.name) (\(portLabel(service.port)))", isOn: $service.enabled)
                }
            } header: {
                Text("Services to check")
            } footer: {
                footer("A service is listed only when its port is open. A missing service may be filtered.")
            }
            Section {
                labeledIntField(
                    title: "Devices checked at once",
                    value: Binding(
                        get: { model.preferences.concurrency },
                        set: { model.preferences.concurrency = min(512, max(1, $0)) }
                    ),
                    rangeHint: "1–512"
                )
                labeledIntField(
                    title: "Name lookups at once",
                    value: Binding(
                        get: { model.preferences.enrichmentConcurrency },
                        set: { model.preferences.enrichmentConcurrency = min(64, max(1, $0)) }
                    ),
                    rangeHint: "1–64"
                )
                labeledIntField(
                    title: "Connection timeout (ms)",
                    value: Binding(
                        get: { model.preferences.connectTimeoutMs },
                        set: { model.preferences.connectTimeoutMs = min(5000, max(50, $0)) }
                    ),
                    rangeHint: "50–5000"
                )
                labeledIntField(
                    title: "Attempts per device",
                    value: Binding(
                        get: { model.preferences.probeRetries },
                        set: { model.preferences.probeRetries = min(5, max(1, $0)) }
                    ),
                    rangeHint: "1–5"
                )
            } header: {
                Text("Performance")
            } footer: {
                footer("More simultaneous checks scan faster but can strain routers.")
            }
        }
        .formStyle(.grouped)
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labeledIntField(title: String, value: Binding<Int>, rangeHint: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number.grouping(.never))
                .labelsHidden()
                .frame(width: 64)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
            Text(rangeHint)
                .font(.caption2)
                .foregroundStyle(OLSTheme.mutedText)
        }
    }

    private func portLabel(_ port: UInt16) -> String {
        // Avoid locale thousands separators (3389, not 3,389).
        String(port)
    }
}
