import Foundation
import Combine

@MainActor
final class TimesheetStore: ObservableObject {
    @Published private(set) var document = TimesheetDocument()
    @Published private(set) var isReady = false
    @Published var errorMessage: String?

    private let directory: URL
    private var lastLoadedData: Data?

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.directory = base
        load()
    }

    var previousSnapshotAvailable: Bool { DiskStore.previousExists(in: directory) }

    private func load() {
        do {
            let state = try DiskStore.bootstrap(in: directory)
            document = state.document
            lastLoadedData = state.bytes
            isReady = true
        } catch {
            isReady = false
            errorMessage = "Saved records could not be loaded: \(error.localizedDescription). No new records will be written until you restore or recover the file."
        }
    }

    func refreshFromDisk() {
        guard isReady else { return }
        do {
            let state = try DiskStore.load(in: directory)
            if state.bytes != lastLoadedData {
                document = state.document
                lastLoadedData = state.bytes
            }
        } catch {
            isReady = false
            errorMessage = "The working file changed or became unreadable. Saving is disabled to protect your records: \(error.localizedDescription)"
        }
    }

    private func commit(_ candidate: TimesheetDocument, allowReplacement: Bool = false) throws {
        if !allowReplacement {
            guard isReady else { throw TimesheetError.invalid("Local storage is not ready. Restore your backup first.") }
        }
        do {
            let bytes = try DiskStore.save(candidate, in: directory,
                                           expectedBytes: lastLoadedData,
                                           allowReplacement: allowReplacement)
            document = candidate
            lastLoadedData = bytes
            isReady = true
        } catch {
            if !allowReplacement { refreshFromDisk() }
            throw error
        }
    }

    func upsert(_ shift: Shift) throws {
        var next = document
        if let index = next.shifts.firstIndex(where: { $0.id == shift.id }) {
            next.shifts[index] = shift
        } else { next.shifts.append(shift) }
        try commit(next)
    }

    func delete(id: UUID) throws {
        var next = document
        guard next.shifts.contains(where: { $0.id == id }) else {
            throw TimesheetError.invalid("Session no longer exists.")
        }
        next.shifts.removeAll { $0.id == id }
        try commit(next)
    }

    func saveSettings(_ settings: JobSettings) throws {
        var next = document
        next.settings = settings
        try commit(next)
    }

    func backupData() throws -> Data {
        guard isReady else { throw TimesheetError.invalid("Local data is unavailable. Recover it before exporting.") }
        refreshFromDisk()
        guard isReady else { throw TimesheetError.invalid("Cannot export a damaged working file.") }
        return try JSONCodec.encode(document)
    }

    func restore(_ incoming: TimesheetDocument) throws {
        try commit(incoming, allowReplacement: true)
    }

    func recoverPrevious() throws {
        let incoming = try DiskStore.previousVersion(in: directory)
        try commit(incoming, allowReplacement: true)
    }

    func showError(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}
