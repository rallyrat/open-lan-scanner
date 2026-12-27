import AppKit
import Combine
import Observation
import OpenLANScannerCore
import Sparkle
import SwiftUI

/// App updates through Sparkle. Checks read one public file; nothing about this Mac or its network
/// is added to the request. Sparkle installs an update only if its signature is valid.
@MainActor
@Observable
final class UpdateController: NSObject {
    enum Frequency: TimeInterval, CaseIterable, Identifiable {
        case daily = 86_400, weekly = 604_800, monthly = 2_592_000

        var id: Self { self }
        var label: String {
            switch self {
            case .daily: return "Every day"
            case .weekly: return "Every week"
            case .monthly: return "Every month"
            }
        }

        init(interval: TimeInterval) {
            self = Self.allCases.min { abs($0.rawValue - interval) < abs($1.rawValue - interval) } ?? .daily
        }
    }

    static let betaKey = "ols.updates.beta"

    let version: String
    let build: String
    private(set) var canCheck = false
    private(set) var lastChecked: Date?
    /// Newest version seen in this session, when it differs from this one or was confirmed current.
    private(set) var latestVersion: String?
    private(set) var problem: String?
    /// Why this copy cannot replace itself, with what to do about it.
    let locationProblem: String?

    var checksAutomatically = false {
        didSet { if let updater, updater.automaticallyChecksForUpdates != checksAutomatically { updater.automaticallyChecksForUpdates = checksAutomatically } }
    }
    var downloadsAutomatically = false {
        didSet { if let updater, updater.automaticallyDownloadsUpdates != downloadsAutomatically { updater.automaticallyDownloadsUpdates = downloadsAutomatically } }
    }
    var frequency = Frequency.daily {
        didSet { if let updater, oldValue != frequency { updater.updateCheckInterval = frequency.rawValue } }
    }
    var receivesBeta: Bool {
        didSet {
            defaults.set(receivesBeta, forKey: Self.betaKey)
            if oldValue != receivesBeta { updater?.resetUpdateCycleAfterShortDelay() }
        }
    }

    /// Set by the app. An update never appears over, or relaunches during, a scan.
    @ObservationIgnored var isScanning: () -> Bool = { false }
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var updater: SPUUpdater? { controller?.updater }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []
    @ObservationIgnored private(set) var postponedInstall: (() -> Void)?
    @ObservationIgnored private(set) var hasPostponedReminder = false

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard, isEnabled: Bool = true) {
        self.defaults = defaults
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        receivesBeta = defaults.bool(forKey: Self.betaKey)
        locationProblem = Self.locationProblem(for: bundle.bundleURL)
        super.init()
        guard isEnabled, Self.isConfigured(bundle) else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
        )
        self.controller = controller
        do {
            try controller.updater.start()
        } catch {
            problem = "Updates could not start: \(error.localizedDescription)"
            self.controller = nil
            return
        }
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).sink { [weak self] in self?.canCheck = $0 }.store(in: &subscriptions)
        updater.publisher(for: \.automaticallyChecksForUpdates).sink { [weak self] value in
            if self?.checksAutomatically != value { self?.checksAutomatically = value }
        }.store(in: &subscriptions)
        updater.publisher(for: \.automaticallyDownloadsUpdates).sink { [weak self] value in
            if self?.downloadsAutomatically != value { self?.downloadsAutomatically = value }
        }.store(in: &subscriptions)
        frequency = Frequency(interval: updater.updateCheckInterval)
        lastChecked = updater.lastUpdateCheckDate
    }

    /// Both values come from the signed bundle, and only release builds have them.
    private static func isConfigured(_ bundle: Bundle) -> Bool {
        ["SUFeedURL", "SUPublicEDKey"].allSatisfy {
            !(bundle.object(forInfoDictionaryKey: $0) as? String ?? "").isEmpty
        }
    }

    static func locationProblem(for app: URL) -> String? {
        // macOS runs a quarantined app from a hidden read-only copy until it is moved in Finder.
        let readOnly = (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        guard readOnly || app.path.contains("/AppTranslocation/") else { return nil }
        return "Open LAN Scanner can’t update itself from here. Drag it to your Applications folder, eject the disk image, and open that copy."
    }

    var isAvailable: Bool { controller != nil }

    func checkForUpdates() {
        if let locationProblem {
            let alert = NSAlert()
            alert.messageText = "Move to Applications to update"
            alert.informativeText = locationProblem
            alert.runModal()
            return
        }
        controller?.checkForUpdates(nil)
    }

    /// Call when a scan ends. Whatever waited for it happens now.
    func scanDidEnd() {
        if let install = postponedInstall {
            postponedInstall = nil
            install()
        } else if hasPostponedReminder {
            hasPostponedReminder = false
            controller?.checkForUpdates(nil)
        }
    }

    // MARK: - Decisions, separate from Sparkle so they can be tested

    /// Returns true when the relaunch must wait, keeping the handler for `scanDidEnd`.
    func postponeInstall(_ install: @escaping () -> Void) -> Bool {
        guard isScanning() else { return false }
        postponedInstall = install
        return true
    }

    func shouldShowReminder() -> Bool {
        guard isScanning() else { return true }
        hasPostponedReminder = true
        return false
    }

    var channels: Set<String> { receivesBeta ? ["beta"] : [] }

    fileprivate func finished(_ error: Error?) {
        lastChecked = updater?.lastUpdateCheckDate
        guard let error = error as NSError? else { problem = nil; return }
        let quiet: Set<Int> = [Int(SUError.noUpdateError.rawValue), Int(SUError.installationCanceledError.rawValue)]
        problem = error.domain == SUSparkleErrorDomain && quiet.contains(error.code) ? nil : error.localizedDescription
    }
}

extension UpdateController: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> { channels }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { latestVersion = item.displayVersionString }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        let latest = (error as NSError).userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem
        latestVersion = latest?.displayVersionString ?? latestVersion
    }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool { postponeInstall(installHandler) }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        finished(error)
    }
}

extension UpdateController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { shouldShowReminder() }
}

@MainActor
struct UpdateSettings: View {
    @Bindable var updates: UpdateController

    var body: some View {
        Form {
            Section("Version") {
                LabeledContent("Installed", value: "\(updates.version) (build \(updates.build))")
                LabeledContent("Latest", value: updates.latestVersion ?? "Not checked yet")
                LabeledContent("Last checked", value: updates.lastChecked?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                HStack {
                    Button("Check Now") { updates.checkForUpdates() }.disabled(!updates.canCheck)
                    Spacer()
                    Link("View Release Notes", destination: ProjectLinks.releases.appendingPathComponent("tag/v\(updates.version)"))
                    Link("View GitHub Releases", destination: ProjectLinks.releases)
                }
                if let problem = updates.locationProblem ?? updates.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(OLSTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !updates.isAvailable, updates.problem == nil {
                    Text("This build does not check for updates. Get new versions from GitHub Releases.")
                        .foregroundStyle(OLSTheme.mutedText)
                }
            }
            Section {
                Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
                Picker("Check", selection: $updates.frequency) {
                    ForEach(UpdateController.Frequency.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!updates.checksAutomatically)
                Toggle("Download updates automatically", isOn: $updates.downloadsAutomatically)
                    .disabled(!updates.checksAutomatically)
                Toggle("Include beta versions", isOn: $updates.receivesBeta)
            } header: {
                Text("Automatic updates")
            } footer: {
                Text("A check reads one public file and sends no information about you, this Mac, or your network. Updates must carry a valid signature, and never interrupt a scan.")
                    .foregroundStyle(OLSTheme.mutedText)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!updates.isAvailable)
        }
        .formStyle(.grouped)
    }
}
