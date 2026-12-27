import Foundation
import Observation
import OpenLANScannerCore

/// The vendor database as Settings shows it, and the three ways to change it.
@MainActor
@Observable
final class VendorDatabaseModel {
    enum Activity: Equatable {
        case idle
        case loading
        case updating(Double)
    }

    private(set) var activity = Activity.idle
    private(set) var metadata = VendorDatabase.Metadata(version: "", source: "", entryCount: 0)
    private(set) var origin = VendorStore.Origin.none
    private(set) var fileSize = 0
    /// When this Mac last installed a database. Nil for the copy inside the app.
    private(set) var installedAt: Date?
    private(set) var message: String?
    private(set) var failure: String?

    @ObservationIgnored let directory: VendorDirectory
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let store: VendorStore?
    @ObservationIgnored private let updater: VendorUpdater
    @ObservationIgnored private var task: Task<Void, Never>?

    init(store: VendorStore?, directory: VendorDirectory = VendorDirectory(), updater: VendorUpdater = VendorUpdater()) {
        self.store = store
        self.directory = directory
        self.updater = updater
    }

    var isBusy: Bool { activity != .idle }
    var canUpdate: Bool { store != nil }

    func load() {
        guard let store else { return }
        run(.loading) { _ in store.load() } then: { loaded in
            guard loaded.recovered else { return }
            self.failure = loaded.origin == .previous
                ? "The downloaded database was damaged, so the previous one is in use."
                : "The downloaded database was damaged, so the bundled one is in use."
        }
    }

    func update() {
        guard let store else { return }
        let updater = updater
        let before = metadata
        run(.updating(0)) { progress in
            try store.install(try await updater.fetch(progress: progress))
        } then: { loaded in
            let now = loaded.database.metadata
            self.message = now.version == before.version && now.entryCount == before.entryCount
                ? "The database is already up to date."
                : "Updated to \(now.version) with \(now.entryCount.formatted()) prefixes."
        }
    }

    func restoreBundled() {
        guard let store else { return }
        run(.loading) { _ in try store.restoreBundled() } then: { _ in self.message = "The bundled database is in use." }
    }

    func importCSV(from url: URL) {
        guard let store else { return }
        run(.loading) { _ in try store.importCSV(from: url) } then: { loaded in
            self.message = "Imported \(url.lastPathComponent). The database now has \(loaded.database.metadata.entryCount.formatted()) prefixes."
        }
    }

    func cancel() { task?.cancel() }

    /// For tests and orderly shutdown.
    func waitUntilIdle() async { await task?.value }

    private func run(
        _ start: Activity,
        _ work: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> VendorStore.Loaded,
        then finish: @escaping (VendorStore.Loaded) -> Void
    ) {
        guard !isBusy else { return }
        activity = start
        message = nil
        failure = nil
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, case .updating(let shown) = self.activity, value > shown else { return }
                self.activity = .updating(value)
            }
        }
        let job = Task.detached(priority: .userInitiated) { try await work(report) }
        task = Task {
            let result = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
            activity = .idle
            switch result {
            case .success(let loaded):
                show(loaded)
                finish(loaded)
                onChange()
            case .failure(let error):
                failure = Self.explain(error)
            }
        }
    }

    private func show(_ loaded: VendorStore.Loaded) {
        directory.database = loaded.database
        metadata = loaded.database.metadata
        origin = loaded.origin
        let values = try? loaded.url?.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        fileSize = values?.fileSize ?? 0
        installedAt = loaded.origin == .bundled ? nil : values?.contentModificationDate
    }

    private static func explain(_ error: Error) -> String {
        let kept = "The database you had is still in use."
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return "Update cancelled. \(kept)" }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?, .networkConnectionLost?, .dataNotAllowed?:
            return "This Mac is offline. Connect to the internet and try again. \(kept)"
        case .badServerResponse?, .cannotFindHost?, .cannotConnectToHost?, .timedOut?:
            return "The IEEE website did not respond as expected. Try again later. \(kept)"
        default:
            return "\(error.localizedDescription) \(kept)"
        }
    }
}
