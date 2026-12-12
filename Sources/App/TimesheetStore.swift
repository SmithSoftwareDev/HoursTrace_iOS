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

    func upsert(_ shift: Shift, replacing original: Shift?) throws {
        var next = document
        let index = next.shifts.firstIndex { $0.id == shift.id }
        try verify(index.map { next.shifts[$0] }, matches: original, record: "shift")
        next.upsert(shift)
        try commit(next)
    }

    func delete(_ shift: Shift) throws {
        var next = document
        let index = next.shifts.firstIndex { $0.id == shift.id }
        try verify(index.map { next.shifts[$0] }, matches: shift, record: "shift")
        try next.deleteShift(id: shift.id)
        try commit(next)
    }

    func upsert(_ note: DailyNote, replacing original: DailyNote?) throws {
        var next = document
        try verify(next.dailyNote(for: note.day), matches: original, record: "daily note")
        next.upsert(note)
        try commit(next)
    }

    func delete(_ note: DailyNote) throws {
        var next = document
        try verify(next.dailyNote(for: note.day), matches: note, record: "daily note")
        try next.deleteDailyNote(for: note.day)
        try commit(next)
    }

    func upsert(_ transaction: FinancialTransaction, replacing original: FinancialTransaction?) throws {
        var next = document
        try verify(next.transactions.first { $0.id == transaction.id }, matches: original, record: "transaction")
        next.upsert(transaction)
        try commit(next)
    }

    func delete(_ transaction: FinancialTransaction) throws {
        var next = document
        try verify(next.transactions.first { $0.id == transaction.id }, matches: transaction, record: "transaction")
        try next.deleteTransaction(id: transaction.id)
        try commit(next)
    }

    func saveSettings(_ settings: JobSettings, replacing original: JobSettings) throws {
        var next = document
        try verify(next.settings, matches: original, record: "settings record")
        next.settings = settings
        try commit(next)
    }

    private func verify<Record: Equatable>(_ current: Record?, matches original: Record?, record: String) throws {
        guard current == original else {
            throw TimesheetError.invalid("This \(record) changed while it was open. Reopen it to see the saved version.")
        }
    }

    func backupData() throws -> Data {
        try JSONCodec.encode(documentForExport())
    }

    func allRecordsCSV() throws -> Data {
        let document = try documentForExport()
        let report = TimeMath.report(document, period: .all, containing: Date())
        return TimeMath.csvReport(document, report: report)
    }

    private func documentForExport() throws -> TimesheetDocument {
        guard isReady else { throw TimesheetError.invalid("Local data is unavailable. Recover it before exporting.") }
        refreshFromDisk()
        guard isReady else { throw TimesheetError.invalid("Cannot export a damaged working file.") }
        return document
    }

    func restore(_ incoming: TimesheetDocument) throws {
        try commit(incoming, allowReplacement: true)
    }

    func recoverPrevious() throws {
        let calendar = lastLoadedData == nil ? Calendar.current : document.calendar
        let incoming = try DiskStore.previousVersion(in: directory, calendar: calendar)
        try commit(incoming, allowReplacement: true)
    }

    func showError(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}
