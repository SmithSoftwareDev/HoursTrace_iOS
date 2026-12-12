import Foundation
#if canImport(Combine)
import Combine
extension TimesheetStore: ObservableObject {}
#endif

@MainActor
final class TimesheetStore {
    #if canImport(Combine)
    @Published
    #endif
    private(set) var document = TimesheetDocument()
    #if canImport(Combine)
    @Published
    #endif
    private(set) var isReady = false
    #if canImport(Combine)
    @Published
    #endif
    var errorMessage: String?

    // Each editor must still refer to the exact ledger it opened.
    private(set) var revision = UUID()
    private let directory: URL
    private var lastLoadedData: Data?

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.directory = base
        load()
    }

    var previousSnapshotAvailable: Bool { DiskStore.previousExists(in: directory) }

    private func accept(_ document: TimesheetDocument, bytes: Data) {
        revision = UUID()
        lastLoadedData = bytes
        self.document = document
        isReady = true
        errorMessage = nil
    }

    private func load() {
        do {
            let state = try DiskStore.bootstrap(in: directory)
            accept(state.document, bytes: state.bytes)
        } catch {
            isReady = false
            errorMessage = "Saved records could not be loaded: \(error.localizedDescription). Unlock your iPhone and retry before considering recovery."
        }
    }

    func refreshFromDisk() {
        do {
            if isReady, try JSONCodec.readFile(DiskStore.workingFile(in: directory)) == lastLoadedData { return }
            let state = try DiskStore.load(in: directory)
            if state.bytes == lastLoadedData {
                // A temporary read failure should not invalidate a still-current draft.
                isReady = true
                errorMessage = nil
            } else {
                accept(state.document, bytes: state.bytes)
            }
        } catch {
            isReady = false
            errorMessage = "The working file changed or became unreadable. Saving is disabled to protect your records: \(error.localizedDescription)"
        }
    }

    private func commit(_ candidate: TimesheetDocument, revision: UUID) throws {
        guard isReady, revision == self.revision else {
            throw TimesheetError.invalid("The ledger changed or is unavailable. Reopen the editor before saving.")
        }
        do {
            let bytes = try DiskStore.save(candidate, in: directory, expectedBytes: lastLoadedData)
            accept(candidate, bytes: bytes)
        } catch {
            refreshFromDisk()
            throw error
        }
    }

    func upsert(_ shift: Shift, replacing original: Shift?, revision: UUID) throws {
        var next = document
        let index = next.shifts.firstIndex { $0.id == shift.id }
        try verify(index.map { next.shifts[$0] }, matches: original, record: "shift")
        next.upsert(shift)
        try commit(next, revision: revision)
    }

    func delete(_ shift: Shift, revision: UUID) throws {
        var next = document
        let index = next.shifts.firstIndex { $0.id == shift.id }
        try verify(index.map { next.shifts[$0] }, matches: shift, record: "shift")
        try next.deleteShift(id: shift.id)
        try commit(next, revision: revision)
    }

    func upsert(_ note: DailyNote, replacing original: DailyNote?, revision: UUID) throws {
        var next = document
        try verify(next.dailyNote(for: note.day), matches: original, record: "daily note")
        next.upsert(note)
        try commit(next, revision: revision)
    }

    func delete(_ note: DailyNote, revision: UUID) throws {
        var next = document
        try verify(next.dailyNote(for: note.day), matches: note, record: "daily note")
        try next.deleteDailyNote(for: note.day)
        try commit(next, revision: revision)
    }

    func upsert(_ transaction: FinancialTransaction, replacing original: FinancialTransaction?, revision: UUID) throws {
        var next = document
        try verify(next.transactions.first { $0.id == transaction.id }, matches: original, record: "transaction")
        next.upsert(transaction)
        try commit(next, revision: revision)
    }

    func delete(_ transaction: FinancialTransaction, revision: UUID) throws {
        var next = document
        try verify(next.transactions.first { $0.id == transaction.id }, matches: transaction, record: "transaction")
        try next.deleteTransaction(id: transaction.id)
        try commit(next, revision: revision)
    }

    func saveSettings(_ settings: JobSettings, replacing original: JobSettings, revision: UUID) throws {
        var next = document
        try verify(next.settings, matches: original, record: "settings record")
        next.settings = settings
        try commit(next, revision: revision)
    }

    private func verify<Record: Equatable>(_ current: Record?, matches original: Record?, record: String) throws {
        guard current == original else {
            throw TimesheetError.invalid("This \(record) changed while it was open. Reopen it to see the saved version.")
        }
    }

    func backupData() async throws -> Data {
        let snapshot = try documentForExport()
        return try await Task.detached { try JSONCodec.encode(snapshot) }.value
    }

    func allRecordsCSV() async throws -> Data {
        let snapshot = try documentForExport()
        return await Task.detached {
            let report = TimeMath.report(snapshot, period: .all, containing: Date())
            return TimeMath.csvReport(snapshot, report: report)
        }.value
    }

    private func documentForExport() throws -> TimesheetDocument {
        guard isReady else { throw TimesheetError.invalid("Local data is unavailable. Recover it before exporting.") }
        refreshFromDisk()
        guard isReady else { throw TimesheetError.invalid("Cannot export a damaged working file.") }
        return document
    }

    func previewReplacement(backup: TimesheetDocument?) throws -> DiskStore.Replacement {
        let calendar = lastLoadedData == nil ? Calendar.current : document.calendar
        let review = try DiskStore.preview(in: directory, backup: backup, calendar: calendar)
        if isReady && review.working != lastLoadedData {
            refreshFromDisk()
            throw TimesheetError.invalid("The ledger changed. Review the latest records before replacing them.")
        }
        return review
    }

    func restore(_ preview: DiskStore.Replacement) throws {
        do {
            let written = try DiskStore.replace(preview, in: directory)
            let state = try DiskStore.load(in: directory)
            guard state.bytes == written, state.document == preview.document else {
                throw TimesheetError.invalid("Could not verify the replacement. Check the saved ledger.")
            }
            accept(state.document, bytes: state.bytes)
        } catch {
            refreshFromDisk()
            throw error
        }
    }

    static func nextShift(after shift: Shift, calendar: Calendar) -> Shift {
        let sameDay = calendar.startOfDay(for: shift.start) == calendar.startOfDay(for: shift.end)
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: shift.start)
        let start = sameDay ? shift.end : (morning ?? shift.start)
        // A second tap cannot accept an invented three hours.
        return Shift(start: start, end: start)
    }
}
