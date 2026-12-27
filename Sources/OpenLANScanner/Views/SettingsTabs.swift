import AppKit
import OpenLANScannerCore
import SwiftUI

enum ProjectLinks {
    static let repository = URL(string: "https://github.com/rallyrat/open-lan-scanner")!
    static let releases = URL(string: "https://github.com/rallyrat/open-lan-scanner/releases")!
    static let issues = URL(string: "https://github.com/rallyrat/open-lan-scanner/issues")!
}

@MainActor
private func note(_ text: String) -> some View {
    Text(text)
        .foregroundStyle(OLSTheme.mutedText)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
}

@MainActor
struct VendorDatabaseSettings: View {
    let model: ScanSessionViewModel
    @State private var confirmRestore = false

    private var database: VendorDatabaseModel { model.vendorDatabase }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: database.metadata.version.isEmpty ? "None" : database.metadata.version)
                LabeledContent("Last updated", value: database.installedAt?.formatted(date: .abbreviated, time: .shortened)
                    ?? (database.origin == .bundled ? "Came with this version of the app" : "Never"))
                LabeledContent("Prefixes", value: database.metadata.entryCount.formatted())
                LabeledContent("File size", value: Int64(database.fileSize).formatted(.byteCount(style: .file)))
                LabeledContent("Source", value: database.metadata.source.isEmpty ? "None" : database.metadata.source)
                LabeledContent("Manufacturer logos", value: VendorBrands.shared.all.count.formatted())
            } header: {
                Text("Vendor database")
            } footer: {
                note("Names come from the public IEEE lists of MAC address prefixes. Lookups happen on this Mac. Updating downloads the same three files for everyone and sends nothing about your network.")
            }
            Section {
                HStack {
                    Button("Update Database") { database.update() }
                        .disabled(database.isBusy || !database.canUpdate)
                    Button("Import CSV…") { model.importOUIDataset() }.disabled(database.isBusy || !database.canUpdate)
                    Spacer()
                    Button("Restore Bundled Database…") { confirmRestore = true }
                        .disabled(database.isBusy || database.origin == .bundled || !database.canUpdate)
                }
                if case .updating(let value) = database.activity {
                    HStack {
                        ProgressView(value: value) { Text("Downloading from IEEE") }
                        Button("Cancel") { database.cancel() }
                    }
                }
                if let message = database.message {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(OLSTheme.success)
                }
                if let failure = database.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(OLSTheme.error)
                }
            }
        }
        .formStyle(.grouped)
        .alert("Restore the bundled database?", isPresented: $confirmRestore) {
            Button("Cancel", role: .cancel) {}
            Button("Restore") { database.restoreBundled() }
        } message: {
            Text("Downloaded and imported entries are removed. You can update again at any time.")
        }
    }
}

@MainActor
struct PrivacySettings: View {
    var body: some View {
        Form {
            Section("Stays on this Mac") {
                note("Scan results, addresses, hostnames, favorites, notes, device types, and history are never sent anywhere. The app has no accounts, analytics, or advertising.")
            }
            Section("Local network") {
                note("Scanning contacts the addresses in the range you choose, and nothing else. macOS asks for permission the first time.")
                Button("Open Local Network Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Section("Internet") {
                note("Only two features use the internet, and scanning needs neither. “Update Database” downloads public lists from IEEE when you press it. Update checks read a public file on GitHub Pages, and downloads come from GitHub. As with any website, those servers see this Mac’s internet address.")
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
struct AboutSettings: View {
    let updates: UpdateController

    var body: some View {
        Form {
            Section {
                HStack(spacing: OLSTheme.contentInset) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Open LAN Scanner").font(.title2.weight(.semibold))
                        Text("Version \(updates.version) (build \(updates.build))").monospacedDigit().textSelection(.enabled)
                        Text("Free and open source, MIT License").foregroundStyle(OLSTheme.mutedText)
                    }
                }
                HStack {
                    Link("Source Code", destination: ProjectLinks.repository)
                    Spacer()
                    Link("Report a Problem", destination: ProjectLinks.issues)
                    Spacer()
                    Button("Acknowledgements") {
                        if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                }
            }
            Section("Names and logos") {
                note("Vendor names come from the IEEE Registration Authority. Logos come from Simple Icons and are trademarks of their owners. They identify who made a network adapter and do not mean that a company endorses this app.")
            }
        }
        .formStyle(.grouped)
    }
}
