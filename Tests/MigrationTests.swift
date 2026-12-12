import Foundation
import XCTest
@testable import SplitHoursLogic

final class MigrationTests: XCTestCase {
    private let firstID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let secondID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    private let thirdID = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!

    private var chicago: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private var nativeV1: Data {
        Data("""
        {"schemaVersion":1,
         "settings":{"jobName":"Fixture","hourlyRateCents":1500,"weekStartsMonday":false,
                     "overtimeAfter40Hours":false,"payPeriodAnchor":"2026-11-08T06:00:00Z"},
         "shifts":[
          {"id":"\(firstID)","start":"2026-11-07T15:00:00Z","end":"2026-11-07T17:00:00Z",
           "unpaidBreakMinutes":15,"receivedCents":1600,"notes":"Morning annotation"},
          {"id":"\(secondID)","start":"2026-11-08T04:00:00Z","end":"2026-11-08T08:00:00Z",
           "unpaidBreakMinutes":30,"receivedCents":2400,"notes":"Overnight annotation"},
          {"id":"\(thirdID)","start":"2026-11-08T15:00:00Z","end":"2026-11-08T16:00:00Z",
           "unpaidBreakMinutes":0,"receivedCents":0,"notes":""}
         ]}
        """.utf8)
    }

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SplitHoursTests-\(UUID().uuidString)")
    }

    func testNativeV1PreservesShiftsSettingsAnnotationsAndEachAdvanceOnce() throws {
        let document = try JSONCodec.decode(nativeV1, calendar: chicago)
        XCTAssertEqual(document.schemaVersion, 3)
        XCTAssertEqual(document.ledgerTimeZone.source, .legacyInferred)
        XCTAssertEqual(document.shifts.compactMap(\.hourlyRate),
                       Array(repeating: ShiftRate(cents: 1500, source: .legacyEstimate), count: 3))
        XCTAssertEqual(document.settings.jobName, "Fixture")
        XCTAssertNotNil(document.settings.payPeriodAnchor)
        XCTAssertEqual(document.shifts.map(\.id), [firstID, secondID, thirdID])
        XCTAssertEqual(document.shifts.map(\.notes), ["Morning annotation", "Overnight annotation", ""])
        XCTAssertEqual(document.shifts.map(\.legacyBreakMinutes), [15, 30, 0])
        XCTAssertEqual(document.shifts.map(TimeMath.minutes), [105, 210, 60])
        XCTAssertTrue(document.dailyNotes.isEmpty)
        XCTAssertEqual(document.transactions.map(\.id), [firstID, secondID])
        XCTAssertEqual(document.transactions.map(\.legacyShiftID), [firstID, secondID])
        XCTAssertEqual(document.transactions.map(\.amountCents), [1600, 2400])
        XCTAssertTrue(document.transactions.allSatisfy { $0.category == .paymentReceived })
        XCTAssertEqual(document.transactions.map(\.day.isoDate), ["2026-11-07", "2026-11-07"])

        let upgraded = try JSONCodec.encode(document)
        let restored = try JSONCodec.decode(upgraded)
        XCTAssertEqual(restored, document)
        XCTAssertEqual(try JSONCodec.decode(nativeV1, calendar: chicago), document)
        XCTAssertFalse(String(decoding: upgraded, as: UTF8.self).contains("\"receivedCents\""))
        let report = TimeMath.report(restored, period: .all, containing: Date())
        XCTAssertEqual(report.workedMinutes, 375)
        XCTAssertEqual(report.receivedCents, 4000)
        XCTAssertEqual(report.outstandingCents, 5375)
    }

    func testDeletingMigratedShiftDoesNotDeleteOrMovePayment() throws {
        var document = try JSONCodec.decode(nativeV1, calendar: chicago)
        let payments = document.transactions
        try document.deleteShift(id: secondID)
        XCTAssertEqual(document.transactions, payments)
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document)).transactions, payments)
    }

    func testInvalidLegacyAdvanceAndMissingCurrentCollectionsAreRejected() {
        let negative = String(decoding: nativeV1, as: UTF8.self)
            .replacingOccurrences(of: "\"receivedCents\":1600", with: "\"receivedCents\":-1600")
        XCTAssertThrowsError(try JSONCodec.decode(Data(negative.utf8), calendar: chicago))
        let missing = """
        {"schemaVersion":2,"settings":{"jobName":"Fixture","hourlyRateCents":1500,
         "weekStartsMonday":false,"overtimeAfter40Hours":false},"shifts":[],"dailyNotes":[]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(missing.utf8)))
    }

    func testCurrentSchemaRejectsEmbeddedV1Payment() throws {
        let current = try JSONCodec.encode(JSONCodec.decode(nativeV1, calendar: chicago))
        let mixed = String(decoding: current, as: UTF8.self)
            .replacingOccurrences(of: "\"legacyBreakMinutes\" : 15",
                                  with: "\"legacyBreakMinutes\" : 15, \"receivedCents\" : 1600")
        XCTAssertThrowsError(try JSONCodec.decode(Data(mixed.utf8)))
    }

    func testLegacyWebOvernightValidatesEndOnTheActualLocalDate() {
        let invalid = """
        {"version":1,"settings":{"jobName":"Fixture","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
        "entries":[{"id":"fixture","date":"2026-03-07","start":"22:00","end":"02:30","breakMinutes":0,"notes":""}]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(invalid.utf8), calendar: chicago))
        let valid = invalid.replacingOccurrences(of: "02:30", with: "03:30")
        XCTAssertNoThrow(try JSONCodec.decode(Data(valid.utf8), calendar: chicago))
        XCTAssertEqual(try JSONCodec.decode(Data(valid.utf8), calendar: chicago).shifts.first.map(TimeMath.minutes), 270)
    }

    func testFirstOpenUpgradesNativeV1AndKeepsPreviousRecoveryBytes() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try nativeV1.write(to: DiskStore.workingFile(in: directory), options: .atomic)
        try nativeV1.write(to: DiskStore.previousFile(in: directory), options: .atomic)

        let loaded = try DiskStore.bootstrap(in: directory, calendar: chicago)
        XCTAssertEqual(loaded.document.schemaVersion, 3)
        XCTAssertEqual(try Data(contentsOf: DiskStore.previousFile(in: directory)), nativeV1)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory, calendar: chicago), loaded.document)

        var edited = loaded.document
        edited.settings.jobName = "Edited name"
        let bytes = try DiskStore.save(edited, in: directory, expectedBytes: loaded.bytes)
        XCTAssertEqual(try DiskStore.load(in: directory).document, edited)
        XCTAssertNotEqual(bytes, nativeV1)
        XCTAssertEqual(try Data(contentsOf: DiskStore.previousFile(in: directory)), loaded.bytes)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), loaded.document)
    }

    func testRestoreSnapshotsLatestValidWorkingFileInsteadOfStaleBytes() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let day = try LedgerDay(isoDate: "2026-11-09")
        let modified = TimesheetDocument(dailyNotes: [DailyNote(day: day, text: "External edit")])
        try JSONCodec.encode(modified).write(to: DiskStore.workingFile(in: directory), options: .atomic)

        let incoming = TimesheetDocument(settings: JobSettings(jobName: "Restored backup"))
        try DiskStore.save(incoming, in: directory, expectedBytes: initial.bytes, allowReplacement: true)
        XCTAssertEqual(try DiskStore.load(in: directory).document, incoming)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), modified)
    }

    func testRestoreDoesNotOverwriteLastGoodSnapshotWithCorruption() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let saved = TimesheetDocument(settings: JobSettings(jobName: "Working"))
        let bytes = try DiskStore.save(saved, in: directory, expectedBytes: initial.bytes)
        try Data("{\"schemaVersion\":2}".utf8).write(to: DiskStore.workingFile(in: directory), options: .atomic)
        XCTAssertThrowsError(try DiskStore.load(in: directory))
        try DiskStore.save(saved, in: directory, expectedBytes: bytes, allowReplacement: true)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), initial.document)
        XCTAssertEqual(try DiskStore.load(in: directory).document, saved)
    }

    func testUnreadablePrimaryDoesNotBootstrapEmptyLedger() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let working = DiskStore.workingFile(in: directory)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        XCTAssertThrowsError(try DiskStore.bootstrap(in: directory))
        XCTAssertTrue(try working.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
    }

    func testConcurrentSavesCannotBothReplaceSameWorkingVersion() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let candidates = ["First", "Second"].map { TimesheetDocument(settings: JobSettings(jobName: $0)) }
        let outcomes = SaveOutcomes()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let result = Result {
                try DiskStore.save(candidates[index], in: directory, expectedBytes: initial.bytes)
            }
            outcomes.record(result)
        }
        XCTAssertEqual(outcomes.successes.count, 1)
        XCTAssertEqual(outcomes.failures.count, 1)
        XCTAssertEqual(outcomes.successes.first, try DiskStore.load(in: directory).bytes)
        XCTAssertEqual(try Data(contentsOf: DiskStore.previousFile(in: directory)), initial.bytes)
    }
}

private final class SaveOutcomes: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var successes: [Data] = []
    private(set) var failures: [Error] = []

    func record(_ result: Result<Data, Error>) {
        lock.lock()
        defer { lock.unlock() }
        switch result {
        case .success(let bytes): successes.append(bytes)
        case .failure(let error): failures.append(error)
        }
    }
}
