import OpenLANScannerCore
import SwiftUI

@MainActor
struct PreferencesView: View {
    @Bindable var model: ScanSessionViewModel
    let updates: UpdateController
    @State private var confirmClearHistory = false

    var body: some View {
        TabView {
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
            scanningTab.tabItem { Label("Scanning", systemImage: "dot.radiowaves.left.and.right") }
            appearanceTab.tabItem { Label("Appearance", systemImage: "paintpalette") }
            VendorDatabaseSettings(model: model).tabItem { Label("Vendor Database", systemImage: "building.2") }
            UpdateSettings(updates: updates).tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }
            AboutSettings(updates: updates).tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 640, height: 500)
        // Settings apply as they change, so closing the window never loses an edit.
        .onChange(of: model.preferences) { _, _ in model.savePreferences() }
        .alert("Clear scan history?", isPresented: $confirmClearHistory) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("This removes saved scans from this Mac. Favorites and settings are kept. Until new scans are saved, silent devices show as unknown rather than offline.")
        }
    }

    private var generalTab: some View {
        Form {
            Section {
                Picker("Open with", selection: $model.startupFilter) {
                    ForEach(StartupFilter.allCases) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Results")
            } footer: {
                footer("The devices shown when the app opens. Changing filters while you work does not change this.")
            }
            Section("Saved scans") {
                HStack {
                    Text("Keep recent scans")
                    Spacer()
                    TextField(
                        "Keep recent scans",
                        value: Binding(
                            get: { model.historyRetention },
                            set: { model.historyRetention = min(200, max(5, $0)) }
                        ),
                        format: .number.grouping(.never)
                    )
                    .labelsHidden()
                    .frame(width: 56)
                    .textFieldStyle(.roundedBorder)
                    Stepper("Keep recent scans", value: $model.historyRetention, in: 5...200)
                        .labelsHidden()
                }
                Button("Clear History…", role: .destructive) {
                    confirmClearHistory = true
                }
            }
        }
        .formStyle(.grouped)
    }

    private var appearanceTab: some View {
        Form {
            Section {
                Toggle("Show manufacturer logos", isOn: $model.iconAppearance.showLogos)
                Picker("Logo color", selection: $model.iconAppearance.monochrome) {
                    Text("Original brand colors").tag(false)
                    Text("Monochrome").tag(true)
                }
                .disabled(!model.iconAppearance.showLogos)
                Toggle("Adapt logos to light and dark mode", isOn: $model.iconAppearance.adaptsToAppearance)
                    .disabled(!model.iconAppearance.showLogos || model.iconAppearance.monochrome)
                logoPreview
            } header: {
                Text("Manufacturers")
            } footer: {
                footer("Adapting shows a logo in black or white when its own color would be hard to see.")
            }
            Section("Devices") {
                Toggle("Show device type icons", isOn: $model.iconAppearance.showDeviceTypes)
            }
            Section("Table") {
                Toggle("Compact rows", isOn: $model.compactTableDensity)
                LabeledContent("Columns") {
                    Text("Use View > Columns, or right-click the table header")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var logoPreview: some View {
        HStack(spacing: 18) {
            ForEach(["raspberrypi", "apple", "synology", "ubiquiti", "sonos", "lenovo"], id: \.self) { id in
                if let brand = VendorBrands.shared.all.first(where: { $0.id == id }) {
                    VendorMarkView(mark: .logo(brand), size: NSSize(width: 52, height: 22), appearance: model.iconAppearance)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(model.iconAppearance.showLogos ? 1 : 0.25)
        .accessibilityHidden(true)
    }

    private var scanningTab: some View {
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
            Section("Look up for each device") {
                Toggle("Hostname", isOn: $model.preferences.resolveHostnames)
                Toggle("MAC address", isOn: $model.preferences.lookupNeighbors)
                Toggle("Vendor", isOn: $model.preferences.lookupVendors)
                    .disabled(!model.preferences.lookupNeighbors)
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
            .foregroundStyle(OLSTheme.mutedText)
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
