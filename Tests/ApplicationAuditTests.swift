import Foundation
import XCTest
@testable import SplitHoursLogic

final class ApplicationAuditTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_767_225_600)
    private let utc = TimeZone(identifier: "Etc/UTC")!
    func testShiftStartingDuringReturnToYesterdayStillAdvances() throws {
        let midnight = try Date.ISO8601FormatStyle().parse("2009-11-01T02:30:00Z")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/St_Johns"))
        let shift = Shift(start: midnight + 120, end: midnight + 4200)
        let doc = TimesheetDocument(shifts: [shift], timeZone: zone)
        for period in [ReportPeriod.day, .week, .month] {
            XCTAssertEqual(TimeMath.report(doc, period: period, containing: shift.start).workedMinutes, 58)
            XCTAssertEqual(TimeMath.report(doc, period: period, containing: shift.end).workedMinutes, 10)
        }
    }

    func testMidnightRollbackCanReturnToThePriorMonthAndWorkweek() throws {
        // Newfoundland fell back at 00:01. Saturday and Sunday each occur in two segments.
        let midnight = try Date.ISO8601FormatStyle().parse("2009-11-01T02:30:00Z")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/St_Johns"))
        let shift = Shift(start: midnight - 600, end: midnight + 4200,
                          unpaidBreaks: [WorkBreak(start: midnight + 600, end: midnight + 1200)])
        let doc = TimesheetDocument(settings: JobSettings(hourlyRateCents: 600), shifts: [shift], timeZone: zone)
        let history = TimeMath.hoursHistory(doc)
        XCTAssertEqual(history.map(\.workedMinutes), [11, 59])
        XCTAssertEqual(history.map { $0.slices.count }, [2, 2])
        for period in [ReportPeriod.day, .week, .month] {
            let saturday = TimeMath.report(doc, period: period, containing: midnight - 600)
            let sunday = TimeMath.report(doc, period: period, containing: midnight)
            XCTAssertEqual(saturday.workedMinutes, 59)
            XCTAssertEqual(sunday.workedMinutes, 11)
            XCTAssertEqual(saturday.earnedCents + sunday.earnedCents, 700)
            XCTAssertTrue(String(decoding: TimeMath.csvReport(doc, report: saturday), as: UTF8.self).contains("Timed break,"))
        }
    }

    func testCSVQuotesFollowedByCombiningMarksCannotSplitACell() throws {
        let note = DailyNote(day: try LedgerDay(isoDate: "2026-01-01"), text: "a\"\u{301},=1+2\n東京")
        let doc = TimesheetDocument(dailyNotes: [note])
        let report = TimeMath.report(doc, period: .all, containing: start)
        let csv = String(decoding: TimeMath.csvReport(doc, report: report), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"a\"\"\u{301},=1+2\n東京\""))
    }

    func testMisplacedNativeCollectionsCannotBeSilentlyDropped() throws {
        let valid = try JSONCodec.encode(TimesheetDocument(timeZone: utc))
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        var settings = try XCTUnwrap(root["settings"] as? [String: Any])
        settings["dailyNotes"] = [["day": "2026-02-02", "text": "Misplaced note"]]
        root["settings"] = settings
        let malformed = try JSONSerialization.data(withJSONObject: root)
        XCTAssertThrowsError(try JSONCodec.decode(malformed))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @MainActor
    func testRepeatedPaymentSaveAndChangedIdentifierCannotAddOrReplaceRecords() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let day = try LedgerDay(isoDate: "2026-01-01")
        let payment = FinancialTransaction(day: day, category: .paymentReceived, description: "Partial", amountCents: 305)
        let first = store.revision
        try store.upsert(payment, replacing: nil, revision: first)
        var retry = payment
        retry.id = UUID()
        XCTAssertThrowsError(try store.upsert(retry, replacing: nil, revision: first))
        XCTAssertThrowsError(try store.upsert(payment, replacing: nil, revision: store.revision))
        XCTAssertThrowsError(try store.upsert(retry, replacing: payment, revision: store.revision))
        XCTAssertEqual(try DiskStore.load(in: directory).document.transactions, [payment])
        var edited = payment
        edited.amountCents = 405
        try store.upsert(edited, replacing: payment, revision: store.revision)
        XCTAssertThrowsError(try store.delete(payment, revision: store.revision))
        try store.delete(edited, revision: store.revision)
        XCTAssertTrue(try DiskStore.load(in: directory).document.transactions.isEmpty)
    }

    @MainActor
    func testSaveAndAddAnotherClearsBreaksNotesAndRequiresANewEnd() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        var settings = store.document.settings
        settings.hourlyRateCents = 1500
        try store.saveSettings(settings, replacing: store.document.settings, revision: store.revision)
        let shift = Shift(start: start, end: start + 3600,
                          unpaidBreaks: [WorkBreak(start: start, end: start + 600)], notes: "First")
        try store.upsert(shift, replacing: nil, revision: store.revision)
        let original = store.document
        var next = TimesheetStore.nextShift(after: shift, calendar: TimesheetDocument(timeZone: utc).calendar)
        XCTAssertEqual(next.start, shift.end)
        XCTAssertNotEqual(shift.id, next.id)
        XCTAssertTrue(next.notes.isEmpty && next.unpaidBreaks.isEmpty)
        XCTAssertNil(next.hourlyRate)
        XCTAssertThrowsError(try store.upsert(next, replacing: nil, revision: store.revision))
        next.end = next.start + 3600
        next.start = shift.end - 1
        XCTAssertThrowsError(try store.upsert(next, replacing: nil, revision: store.revision))
        XCTAssertEqual(try DiskStore.load(in: directory).document, original)
        next.start = shift.end
        settings.hourlyRateCents = 2000
        try store.saveSettings(settings, replacing: store.document.settings, revision: store.revision)
        try store.upsert(next, replacing: nil, revision: store.revision)
        let saved = try DiskStore.load(in: directory).document
        XCTAssertEqual(saved.shifts.compactMap { $0.hourlyRate?.cents }, [1500, 2000])
        XCTAssertEqual(TimeMath.report(saved, period: .all, containing: start).earnedCents, 3250)
    }

    @MainActor
    func testEditingOvernightFromContinuationAndDeletingLeavesIndependentNote() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let original = Shift(start: start - 3600, end: start + 3600, hourlyRate: ShiftRate(cents: 1200))
        let day = try LedgerDay(isoDate: "2026-01-01")
        let note = DailyNote(day: day, text: "Independent")
        let backup = TimesheetDocument(shifts: [original], dailyNotes: [note], timeZone: utc)
        try store.restore(store.previewReplacement(backup: backup))
        let continuation = try XCTUnwrap(TimeMath.hoursHistory(store.document).first?.slices.first?.shift)
        var edited = continuation
        edited.end = start + 7200
        try store.upsert(edited, replacing: continuation, revision: store.revision)
        XCTAssertEqual(store.document.shifts, [edited])
        XCTAssertEqual(TimeMath.hoursHistory(store.document).map(\.workedMinutes), [120, 60])
        XCTAssertThrowsError(try store.delete(original, revision: store.revision))
        try store.delete(edited, revision: store.revision)
        let reopened = TimesheetStore(directory: directory)
        XCTAssertEqual(TimeMath.hoursHistory(reopened.document).first?.note, note)
        var updated = note
        updated.text = "Corrected"
        try reopened.upsert(updated, replacing: note, revision: reopened.revision)
        XCTAssertThrowsError(try reopened.delete(note, revision: reopened.revision))
        try reopened.delete(updated, revision: reopened.revision)
        XCTAssertTrue(TimeMath.hoursHistory(try DiskStore.load(in: directory).document).isEmpty)
    }

    @MainActor
    func testRefreshingAnotherLedgerInvalidatesEvenNewDraftsAndUnchangedSettings() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let revision = store.revision
        let settings = store.document.settings
        let external = TimesheetDocument(settings: settings, shifts: [Shift(start: start, end: start + 60)],
                                         timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        try JSONCodec.encode(external).write(to: DiskStore.workingFile(in: directory))
        store.refreshFromDisk()
        let day = try LedgerDay(isoDate: "2026-01-01")
        let payment = FinancialTransaction(day: day, category: .paymentReceived, description: "Old", amountCents: 100)
        XCTAssertThrowsError(try store.upsert(payment, replacing: nil, revision: revision))
        XCTAssertThrowsError(try store.upsert(DailyNote(day: day, text: "Old"), replacing: nil, revision: revision))
        XCTAssertThrowsError(try store.upsert(Shift(start: start + 120, end: start + 240), replacing: nil, revision: revision))
        XCTAssertThrowsError(try store.saveSettings(JobSettings(jobName: "Old"), replacing: settings, revision: revision))
        XCTAssertEqual(try DiskStore.load(in: directory).document, external)
    }

    @MainActor
    func testStaleRestoreOrRecoveryConfirmationRefusesChangedFiles() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let backup = TimesheetDocument(settings: JobSettings(jobName: "Backup"))
        let restore = try store.previewReplacement(backup: backup)
        let saved = JobSettings(jobName: "New local settings")
        try store.saveSettings(saved, replacing: store.document.settings, revision: store.revision)
        XCTAssertThrowsError(try store.restore(restore))
        let previous = try store.previewReplacement(backup: nil)
        try JSONCodec.encode(backup).write(to: DiskStore.previousFile(in: directory))
        XCTAssertThrowsError(try store.restore(previous))
        XCTAssertEqual(try DiskStore.load(in: directory).document.settings, saved)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), backup)
    }

    @MainActor
    func testRecoveryRequiresReadableSnapshotAndVerifiedReopen() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let original = store.document
        let primary = DiskStore.workingFile(in: directory)
        let previous = DiskStore.previousFile(in: directory)
        try Data("broken".utf8).write(to: previous)
        try Data("truncated".utf8).write(to: primary)
        store.refreshFromDisk()
        XCTAssertFalse(store.isReady)
        XCTAssertThrowsError(try store.previewReplacement(backup: nil))
        XCTAssertEqual(try Data(contentsOf: primary), Data("truncated".utf8))
        do {
            _ = try await store.backupData()
            XCTFail("Damaged storage must not export a placeholder")
        } catch {}
        let good = TimesheetDocument(settings: JobSettings(jobName: "Verified"), timeZone: utc)
        try JSONCodec.encode(good).write(to: previous)
        let recovery = try store.previewReplacement(backup: nil)
        XCTAssertTrue(recovery.isRecovery)
        try store.restore(recovery)
        XCTAssertTrue(store.isReady)
        XCTAssertEqual(TimesheetStore(directory: directory).document, good)
        try store.restore(store.previewReplacement(backup: original))
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), good)
        XCTAssertEqual(try DiskStore.bootstrap(in: directory).document, original)
    }

    @MainActor
    func testCompleteStoreExportsMatchMoneyHoursAndProvenanceAfterReopen() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let day = try LedgerDay(isoDate: "2026-01-01")
        let note = DailyNote(day: day, text: "☕\nSample")
        let transactions = zip(TransactionCategory.allCases, [400, 50, 20, 100]).map {
            FinancialTransaction(day: day, category: $0, description: $0.label, amountCents: $1)
        }
        let shifts = [Shift(start: start - 60, end: start + 60,
                            hourlyRate: ShiftRate(cents: 1530, source: .legacyEstimate))]
        let doc = TimesheetDocument(shifts: shifts, dailyNotes: [note], transactions: transactions, timeZone: utc)
        try store.restore(store.previewReplacement(backup: doc))
        let reopened = TimesheetStore(directory: directory)
        let json = try await reopened.backupData()
        let csv = String(decoding: try await reopened.allRecordsCSV(), as: UTF8.self)
        XCTAssertEqual(try JSONCodec.decode(json), doc)
        XCTAssertEqual(TimeMath.report(reopened.document, period: .all, containing: start).outstandingCents, -279)
        XCTAssertTrue(csv.contains("0.51,4.00,0.50,0.20,1.00,-2.79"))
        XCTAssertTrue(csv.contains(note.text))
        XCTAssertTrue(csv.contains("legacyEstimate"))
        for item in transactions { XCTAssertTrue(csv.contains(item.id.uuidString)) }
    }

    func testEditorDollarInputUsesExactCents() {
        for cents in [0, 1, 9, 123, 12345, 1_000_000, 100_000_000] {
            XCTAssertEqual(ViewFormat.parseCents(ViewFormat.rateText(cents)), cents)
        }
        for text in ["", "$1", "1e2", "1.999", "-0.01", "NaN", "1.2.3"] {
            XCTAssertNil(ViewFormat.parseCents(text))
        }
    }

    func testRepeatedClockIntervalsAreDistinguishableEvenWhenNeitherCrossesTheTransition() throws {
        let first = try Date.ISO8601FormatStyle().parse("2026-11-01T06:10:00Z")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        let calendar = TimesheetDocument(timeZone: zone).calendar
        let second = try XCTUnwrap(TimeMath.alternateOccurrence(of: first, calendar: calendar))
        XCTAssertNotEqual(ViewFormat.interval(first, first + 600, calendar: calendar),
                          ViewFormat.interval(second, second + 600, calendar: calendar))
    }

    func testOvernightShortcutFromRepeatedSaturdayUsesUpcomingMidnight() throws {
        let midnight = try Date.ISO8601FormatStyle().parse("2009-11-01T02:30:00Z")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/St_Johns"))
        let calendar = TimesheetDocument(timeZone: zone).calendar
        XCTAssertEqual(TimeMath.overnightEnd(start: midnight + 120, end: midnight - 86400, calendar: calendar),
                       midnight + 3600)
    }

    @MainActor
    func testRetryAfterTemporaryReadFailureOnlyPreservesUnchangedDrafts() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TimesheetStore(directory: directory)
        let revision = store.revision
        let primary = DiskStore.workingFile(in: directory)
        let bytes = try Data(contentsOf: primary)
        try FileManager.default.removeItem(at: primary)
        store.refreshFromDisk()
        XCTAssertFalse(store.isReady)
        let note = DailyNote(day: try LedgerDay(isoDate: "2026-01-01"), text: "Draft")
        XCTAssertThrowsError(try store.upsert(note, replacing: nil, revision: revision))
        XCTAssertFalse(FileManager.default.fileExists(atPath: primary.path))
        try bytes.write(to: primary)
        store.refreshFromDisk()
        XCTAssertTrue(store.isReady)
        XCTAssertNil(store.errorMessage)
        try store.upsert(note, replacing: nil, revision: revision)
        XCTAssertEqual(try DiskStore.load(in: directory).document.dailyNotes, [note])
    }

    func testOversizedFilesAreRejectedDuringRead() throws {
        let url = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 72_000_001)
        try file.close()
        XCTAssertThrowsError(try JSONCodec.readFile(url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("72 MB"))
        }
    }
}
