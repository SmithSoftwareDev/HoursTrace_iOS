import Foundation
import XCTest
@testable import SplitHoursLogic

final class CoreAuditTests: XCTestCase {
    private func calendar(_ name: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: name)!
        return calendar
    }

    private let start = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC

    func testSkippedFridayCannotMoveWeekOrDuplicateSunday() throws {
        let cal = calendar("Pacific/Apia")
        let saturday = try XCTUnwrap(cal.date(from: DateComponents(year: 2011, month: 12, day: 31, hour: 12)))
        let sunday = saturday.addingTimeInterval(86400)
        let thursday = saturday.addingTimeInterval(-86400)
        let document = TimesheetDocument(shifts: [
            Shift(start: saturday, end: saturday.addingTimeInterval(3600)),
            Shift(start: sunday, end: sunday.addingTimeInterval(7200))
        ], timeZone: cal.timeZone)
        let prior = TimeMath.report(document, period: .week, containing: thursday)
        let next = TimeMath.report(document, period: .week, containing: sunday)
        XCTAssertEqual(prior.range, ReportPeriod.week.range(containing: saturday, settings: document.settings, calendar: cal))
        XCTAssertEqual(prior.range.end, next.range.start)
        XCTAssertEqual(prior.workedMinutes + next.workedMinutes, 180)
        let anchored = JobSettings(payPeriodAnchor: sunday)
        let cycle = ReportPeriod.payPeriod.range(containing: thursday, settings: anchored, calendar: cal)
        XCTAssertEqual(cycle.end, cal.startOfDay(for: sunday))
    }

    func testHalfHourRollbackCanSelectEitherOccurrence() throws {
        let cal = calendar("Australia/Lord_Howe")
        let first = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-04-04T14:45:00Z"))
        let second = first.addingTimeInterval(1800)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: first, calendar: cal), second)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: second, calendar: cal), first)
        let shift = Shift(start: first, end: second)
        XCTAssertEqual(TimeMath.report(TimesheetDocument(shifts: [shift], timeZone: cal.timeZone), period: .day,
                                       containing: first).workedMinutes, 30)
    }

    private func legacy(_ timestamp: String, extra: String = "") -> Data {
        Data("""
        {"schemaVersion":1,"settings":{"jobName":"Fixture","hourlyRateCents":100,
        "weekStartsMonday":false,"overtimeAfter40Hours":false},"shifts":[
        {"id":"00000000-0000-4000-8000-000000000001","start":"\(timestamp)",
        "end":"2026-03-02T10:00:00Z","notes":"old","unpaidBreakMinutes":0,"receivedCents":3\(extra)}]}
        """.utf8)
    }

    func testNativeV1RejectsNormalizedOrTrailingGarbageDates() throws {
        XCTAssertThrowsError(try JSONCodec.decode(legacy("2026-02-30T09:00:00Z")))
        XCTAssertThrowsError(try JSONCodec.decode(legacy("2026-03-02T09:00:00Zjunk")))
        let valid = try JSONCodec.decode(legacy("2026-03-02T10:00:00+01:00"))
        XCTAssertEqual(valid.shifts.map(TimeMath.minutes), [60])
    }

    func testMixedFormatsCannotDiscardBreaksOrWebPayments() {
        XCTAssertThrowsError(try JSONCodec.decode(legacy("2026-03-02T09:00:00Z",
            extra: #","unpaidBreaks":[{"start":1,"end":2}]"#)))
        let web = """
        {"version":1,"settings":{"jobName":"Job","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
         "entries":[{"id":"1","date":"2026-03-02","start":"10:00","end":"12:00","breakMinutes":0,
                     "notes":"","receivedCents":500}]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(web.utf8)))
        let mixed = web.replacingOccurrences(of: #""receivedCents":500"#, with: #""description":"fixture""#)
            .replacingOccurrences(of: #""version":1"#, with: #""version":1,"transactions":[{}]"#)
        XCTAssertThrowsError(try JSONCodec.decode(Data(mixed.utf8)))
    }

    func testDuplicateKeysCannotHideRecordsOrChangeCents() throws {
        let raw = try JSONCodec.encode(TimesheetDocument(dailyNotes: [
            DailyNote(day: LedgerDay(containing: start), text: "Note")
        ]))
        let duplicate = String(decoding: raw, as: UTF8.self)
            .replacingOccurrences(of: #""dailyNotes" :"#, with: #""daily\u004eotes":[],"dailyNotes":"#)
        XCTAssertThrowsError(try JSONCodec.decode(Data(duplicate.utf8)))
        XCTAssertThrowsError(try JSONCodec.decode(legacy("2026-03-02T09:00:00Z", extra: #","receivedCents":40"#)))
    }

    func testImportRejectsFractionalCentsRoundedByDecoder() {
        let raw = String(decoding: legacy("2026-03-02T09:00:00Z"), as: UTF8.self)
            .replacingOccurrences(of: #""receivedCents":3"#, with: #""receivedCents":3.00000000000000000001"#)
        XCTAssertThrowsError(try JSONCodec.decode(Data(raw.utf8)))
    }

    func testDuplicateLegacyProvenanceCannotDoubleCountPayment() throws {
        let source = UUID()
        let payments = (0..<2).map { _ in
            FinancialTransaction(day: LedgerDay(containing: start), category: .paymentReceived,
                                 description: "Imported advance", amountCents: 100, legacyShiftID: source)
        }
        XCTAssertThrowsError(try JSONCodec.encode(TimesheetDocument(transactions: payments)))
    }

    func testNoOpSavePreservesRecoverablePreviousVersion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try DiskStore.bootstrap(in: directory)
        let changed = TimesheetDocument(settings: JobSettings(jobName: "Changed"))
        let bytes = try DiskStore.save(changed, in: directory, expectedBytes: original.bytes)
        try DiskStore.save(changed, in: directory, expectedBytes: bytes)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), original.document)
    }

    func testCSVGuardsCombiningMarksAndInvisiblePrefixes() throws {
        let day = LedgerDay(containing: start)
        for text in ["=\u{301}1", "\u{feff}=1", "\t+1", "\u{200b}@test", "＝1+2"] {
            let document = TimesheetDocument(dailyNotes: [DailyNote(day: day, text: text)])
            let report = TimeMath.report(document, period: .all, containing: start)
            let csv = String(decoding: TimeMath.csvReport(document, report: report), as: UTF8.self)
            XCTAssertTrue(csv.contains("\"'\(text)\""), text)
        }
    }

    func testChangingDefaultAndDeviceZonePreservesExistingWork() throws {
        let utc = calendar()
        let west = calendar("America/Los_Angeles")
        let shift = Shift(start: start, end: start.addingTimeInterval(3600))
        let note = DailyNote(day: LedgerDay(containing: start, calendar: utc), text: "Thursday")
        var document = TimesheetDocument(settings: JobSettings(hourlyRateCents: 1500), shifts: [shift], dailyNotes: [note], timeZone: utc.timeZone)
        let noon = start.addingTimeInterval(43200)
        let original = TimeMath.report(document, period: .day, containing: noon)
        XCTAssertEqual(original.earnedCents, 1500)
        let reopened = try JSONCodec.decode(JSONCodec.encode(document), calendar: west)
        let moved = TimeMath.report(reopened, period: .day, containing: noon)
        XCTAssertEqual(moved.workedMinutes, 60)
        XCTAssertEqual(moved.dailyNotes, [note])
        document.settings.hourlyRateCents = 2000
        XCTAssertEqual(TimeMath.report(document, period: .all, containing: noon).earnedCents, 1500)
    }
    func testInterruptedSaveBeforePrimaryReplacementRetainsOlderSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let current = TimesheetDocument(settings: JobSettings(jobName: "Current"))
        let bytes = try DiskStore.save(current, in: directory, expectedBytes: initial.bytes)
        try bytes.write(to: DiskStore.stagedSnapshot(in: directory), options: .atomic)
        XCTAssertEqual(try DiskStore.bootstrap(in: directory).document, current)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), initial.document)
    }

    func testInterruptedSaveAfterPrimaryReplacementRecoversLastWorkingBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let prior = TimesheetDocument(settings: JobSettings(jobName: "Last working version"))
        let bytes = try DiskStore.save(prior, in: directory, expectedBytes: initial.bytes)
        try bytes.write(to: DiskStore.stagedSnapshot(in: directory), options: .atomic)
        let current = TimesheetDocument(settings: JobSettings(jobName: "New version"))
        try JSONCodec.encode(current).write(to: DiskStore.workingFile(in: directory), options: .atomic)
        XCTAssertEqual(try DiskStore.bootstrap(in: directory).document, current)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), prior)
        XCTAssertEqual(try Data(contentsOf: DiskStore.previousFile(in: directory)), bytes)
    }

    func testInvalidPrimaryCannotBeOverwrittenAsOrdinaryEditEvenWithMatchingBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let corrupt = Data("truncated".utf8)
        try corrupt.write(to: DiskStore.workingFile(in: directory))
        XCTAssertThrowsError(try DiskStore.save(initial.document, in: directory, expectedBytes: corrupt))
        XCTAssertEqual(try Data(contentsOf: DiskStore.workingFile(in: directory)), corrupt)
    }

    func testKnownOvertimeLaterInWeekSurvivesEarlierUncertainBreak() throws {
        let cal = calendar()
        let sunday = start.addingTimeInterval(3 * 86400)
        let overnight = Shift(start: sunday.addingTimeInterval(-7200), end: sunday.addingTimeInterval(7200),
                              legacyBreakMinutes: 30)
        let shifts = (0..<6).map { offset in
            let morning = sunday.addingTimeInterval(Double(offset * 86400 + 28800))
            return Shift(start: morning, end: morning.addingTimeInterval(28800))
        }
        let settings = JobSettings(hourlyRateCents: 1200, overtimeAfter40Hours: true)
        let doc = TimesheetDocument(settings: settings, shifts: [overnight] + shifts, timeZone: cal.timeZone)
        try TimeMath.validate(doc)
        let friday = TimeMath.report(doc, period: .day, containing: shifts[5].start)
        XCTAssertEqual(friday.overtimeMinutes, 480)
        XCTAssertFalse(friday.hasUnresolvedOvertime)
        XCTAssertEqual(friday.earnedCents, 14400)
        let thursday = TimeMath.report(doc, period: .day, containing: shifts[4].start)
        XCTAssertTrue(thursday.hasUnresolvedOvertime)
        XCTAssertEqual(thursday.overtimeMinutes, 90)
    }

    func testJSONRoundTripOfEscapedKeysInTextAndAllLedgerRecords() throws {
        let day = LedgerDay(containing: start)
        let text = #"{"receivedCents":0.5,"receivedCents":3,"data":[{}]}"# + "\n中👩‍🔧"
        let note = DailyNote(day: day, text: text)
        let entries = TransactionCategory.allCases.map {
            FinancialTransaction(day: day, category: $0, description: "Test", amountCents: 1, notes: text)
        }
        let shift = Shift(start: start, end: start.addingTimeInterval(3600), notes: text)
        let document = TimesheetDocument(shifts: [shift], dailyNotes: [note], transactions: entries)
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document)), document)
    }

    func testIndependentRoundingCanDifferByOneCentAcrossDays() throws {
        let shifts = [start, start.addingTimeInterval(86400)].map {
            Shift(start: $0, end: $0.addingTimeInterval(60))
        }
        let doc = TimesheetDocument(settings: JobSettings(hourlyRateCents: 1530), shifts: shifts, timeZone: calendar().timeZone)
        let totals = shifts.map { TimeMath.report(doc, period: .day, containing: $0.start) }
        XCTAssertEqual(totals.map(\.outstandingCents), [26, 26])
        XCTAssertEqual(TimeMath.report(doc, period: .all, containing: start).outstandingCents, 51)
    }
    func testDamagedStagingFileCannotBlockGoodPrimaryOrPreviousRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try DiskStore.bootstrap(in: directory)
        let current = TimesheetDocument(settings: JobSettings(jobName: "Current"))
        try DiskStore.save(current, in: directory, expectedBytes: initial.bytes)
        try Data("incomplete".utf8).write(to: DiskStore.stagedSnapshot(in: directory))
        XCTAssertEqual(try DiskStore.bootstrap(in: directory).document, current)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory), initial.document)
        try Data("unreadable".utf8).write(to: DiskStore.workingFile(in: directory))
        XCTAssertThrowsError(try DiskStore.bootstrap(in: directory))
        let recovered = try DiskStore.previousVersion(in: directory)
        try DiskStore.save(recovered, in: directory, expectedBytes: nil, allowReplacement: true)
        XCTAssertEqual(try DiskStore.bootstrap(in: directory).document, initial.document)
    }
}
