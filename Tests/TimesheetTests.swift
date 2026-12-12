import Foundation
import XCTest
@testable import SplitHoursLogic

final class TimesheetTests: XCTestCase {
    private var chicago: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        cal.firstWeekday = 1
        return cal
    }
    private func date(_ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int, _ minute: Int = 0) -> Date {
        let calendar = chicago
        return calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                  hour: hour, minute: minute))!
    }
    private func date(_ hour: Int, _ minute: Int = 0) -> Date {
        date(2026, 11, 9, hour, minute)
    }
    private func shift(_ start: Date, _ end: Date, breakMins: Int = 0,
                       id: UUID = UUID(), notes: String = "") -> Shift {
        Shift(id: id, start: start, end: end, notes: notes, legacyBreakMinutes: breakMins)
    }
    private func data(_ shifts: [Shift], rate: Int = 1500,
                      monday: Bool = false, overtime: Bool = false,
                      transactions: [FinancialTransaction] = []) -> TimesheetDocument {
        TimesheetDocument(settings: JobSettings(jobName: "Office", hourlyRateCents: rate,
                                                weekStartsMonday: monday,
                                                overtimeAfter40Hours: overtime), shifts: shifts, transactions: transactions)
    }
    func testEmptyDocumentIsValid() throws { try TimeMath.validate(TimesheetDocument()) }
    func testSplitShiftsSixHoursAndNinetyDollars() throws {
        let doc = data([shift(date(2026, 11, 9, 9), date(2026, 11, 9, 12)),
                        shift(date(2026, 11, 9, 14), date(2026, 11, 9, 17))])
        try TimeMath.validate(doc)
        let total = TimeMath.weekTotals(doc, containing: date(2026, 11, 9, 9), calendar: chicago)
        XCTAssertEqual(total.workedMinutes, 360)
        XCTAssertEqual(total.earnedCents, 9000)
        XCTAssertEqual(total.sessionCount, 2)
        XCTAssertEqual(total.days[1].shifts.count, 2)
    }
    func testUnpaidBreak() throws {
        let x = shift(date(9), date(17), breakMins: 30)
        try TimeMath.validate(x)
        XCTAssertEqual(TimeMath.minutes(for: x), 450)
    }
    func testOvernightAllocatesAtWorkweekBoundary() throws {
        let x = shift(date(2026, 11, 7, 22), date(2026, 11, 8, 2))
        let doc = data([x])
        try TimeMath.validate(doc)
        XCTAssertEqual(TimeMath.minutes(for: x), 240)
        let prev = TimeMath.weekTotals(doc, containing: date(2026, 11, 7, 12), calendar: chicago)
        XCTAssertEqual(prev.workedMinutes, 120)
        let next = TimeMath.weekTotals(doc, containing: date(2026, 11, 8, 12), calendar: chicago)
        XCTAssertEqual(next.workedMinutes, 120)
        XCTAssertEqual(prev.days.last?.shifts.first?.id, next.days.first?.shifts.first?.id)
    }
    func testAdjacentShiftsValid() throws {
        try TimeMath.validate(data([
            shift(date(9), date(12)), shift(date(12), date(15))
        ]))
    }
    func testOverlapRejected() {
        XCTAssertThrowsError(try TimeMath.validate(data([
            shift(date(9), date(12)), shift(date(11), date(14))
        ])))
    }
    func testOvernightOverlapRejected() {
        XCTAssertThrowsError(try TimeMath.validate(data([
            shift(date(2026, 11, 9, 22), date(2026, 11, 10, 2)),
            shift(date(2026, 11, 10, 1), date(2026, 11, 10, 4))
        ])))
    }
    func testDuplicateIDRejected() {
        let id = UUID()
        XCTAssertThrowsError(try TimeMath.validate(data([
            shift(date(9), date(10), id: id),
            shift(date(11), date(12), id: id)
        ])))
    }
    func testZeroLengthRejected() { XCTAssertThrowsError(try TimeMath.validate(shift(date(9), date(9)))) }
    func testNegativeLengthRejected() { XCTAssertThrowsError(try TimeMath.validate(shift(date(11), date(9)))) }
    func testBreakTooLargeRejected() {
        XCTAssertThrowsError(try TimeMath.validate(shift(date(9), date(10), breakMins: 60)))
    }
    func testBreakNegativeRejected() {
        XCTAssertThrowsError(try TimeMath.validate(shift(date(9), date(10), breakMins: -1)))
    }
    func testGreaterThan24HoursRejected() {
        XCTAssertThrowsError(try TimeMath.validate(shift(date(2026,11,9,9),date(2026,11,10,10))))
    }
    func testMondayWorkweek() {
        let sunday = date(2026,11,8,12)
        let monday = TimeMath.weekStart(containing: sunday, monday: true, calendar: chicago)
        XCTAssertEqual(chicago.component(.day, from: monday), 2)
        let sun = TimeMath.weekStart(containing: sunday, monday: false, calendar: chicago)
        XCTAssertEqual(chicago.component(.day, from: sun), 8)
    }
    func testOvertimeCalculation() throws {
        let entries = (0..<6).map { day in
            shift(date(2026,11,8+day,9),date(2026,11,8+day,17))
        }
        let doc = data(entries, rate: 1200, overtime: true)
        try TimeMath.validate(doc)
        let sum = TimeMath.weekTotals(doc, containing: date(2026,11,8,12), calendar: chicago)
        XCTAssertEqual(sum.workedMinutes, 2880)
        XCTAssertEqual(sum.overtimeMinutes, 480)
        XCTAssertEqual(sum.earnedCents, 62400)
    }
    func testReceivedPaymentsDoNotReduceHours() throws {
        let payment = FinancialTransaction(day: LedgerDay(containing: date(9), calendar: chicago),
                                           category: .paymentReceived, description: "Partial payment", amountCents: 2500)
        let doc = data([shift(date(9), date(12))], transactions: [payment])
        let total = TimeMath.weekTotals(doc, containing: date(9), calendar: chicago)
        XCTAssertEqual(total.workedMinutes, 180)
        XCTAssertEqual(total.earnedCents, 4500)
        XCTAssertEqual(total.receivedCents, 2500)
        XCTAssertEqual(total.outstandingCents, 2000)
    }
    func testRatesAndRounding() {
        let doc = data([shift(date(9),date(9,1))], rate: 1551)
        let total = TimeMath.weekTotals(doc, containing: date(9), calendar: chicago)
        XCTAssertEqual(total.earnedCents, 26)
    }
    func testSpringForwardUsesElapsedHours() {
        let x = shift(date(2026,3,8,1,30),date(2026,3,8,3,30))
        XCTAssertEqual(TimeMath.minutes(for:x),60)
    }
    func testJSONRoundTrip() throws {
        let payment = FinancialTransaction(day: LedgerDay(containing: date(9), calendar: chicago),
                                           category: .paymentReceived, description: "Partial payment", amountCents: 1200)
        let original = data([shift(date(9), date(12), notes: "Remote support")], transactions: [payment])
        let encoded = try JSONCodec.encode(original)
        let decoded = try JSONCodec.decode(encoded)
        XCTAssertEqual(original, decoded)
    }
    func testCorruptJSONCannotImport() {
        XCTAssertThrowsError(try JSONCodec.decode(Data("not-json".utf8)))
    }
    func testUnsupportedSchemaCannotImport() throws {
        let text = #"{"schemaVersion":99,"settings":{},"shifts":[]}"#
        XCTAssertThrowsError(try JSONCodec.decode(Data(text.utf8)))
    }
    func testLegacyWebBackupImportsSplitShifts() throws {
        let json = """
        {"app":"SplitHours","formatVersion":1,"data":{"version":1,
        "settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsOn":1,"overtimeAfterMinutes":0},
        "entries":[{"id":"first","date":"2026-11-09","start":"09:00","end":"12:00","breakMinutes":0,"notes":""},
        {"id":"second","date":"2026-11-09","start":"14:00","end":"17:00","breakMinutes":0,"notes":""}]}}
        """
        let doc = try JSONCodec.decode(Data(json.utf8),calendar:chicago)
        XCTAssertTrue(doc.settings.weekStartsMonday)
        XCTAssertEqual(doc.shifts.count,2)
        XCTAssertEqual(TimeMath.weekTotals(doc,containing:date(9),calendar:chicago).workedMinutes,360)
    }
    func testLegacyWebBackupOvernight() throws {
        let json = """
        {"version":1,"settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
        "entries":[{"id":"x","date":"2026-11-09","start":"22:00","end":"02:00","breakMinutes":30,"notes":""}]}
        """
        let doc=try JSONCodec.decode(Data(json.utf8),calendar:chicago)
        XCTAssertEqual(TimeMath.minutes(for:doc.shifts[0]),210)
    }
    func testInvalidLegacyWebDateRejected() {
        let json = """
        {"version":1,"settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
        "entries":[{"id":"x","date":"2026-02-30","start":"09:00","end":"12:00","breakMinutes":0,"notes":""}]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(json.utf8),calendar:chicago))
    }
    func testInvalidLegacyWebBreakRejected() {
        let json = """
        {"version":1,"settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
        "entries":[{"id":"x","date":"2026-11-09","start":"09:00","end":"12:00","breakMinutes":500,"notes":""}]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(json.utf8),calendar:chicago))
    }
    func testEmptyWeekAfterDeletion() {
        let doc = data([])
        XCTAssertEqual(TimeMath.weekTotals(doc, containing:date(9),calendar:chicago).workedMinutes,0)
    }
}

final class DiskStoreTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SplitHours-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func sample(_ startHour: Int = 9) -> Shift {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = cal.date(from: DateComponents(year:2026,month:11,day:9,hour:startHour))!
        let end = cal.date(byAdding:.hour,value:3,to:start)!
        return Shift(start:start,end:end)
    }
    func testBootstrapsEmptyWorkingJSON() throws {
        let dir=try temp();defer {try? FileManager.default.removeItem(at:dir)}
        let state=try DiskStore.bootstrap(in:dir)
        XCTAssertTrue(state.document.shifts.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: DiskStore.workingFile(in:dir).path))
        XCTAssertEqual(try DiskStore.load(in:dir).document,state.document)
    }
    func testSaveAndReopenPreservesMultipleShifts() throws {
        let dir=try temp();defer {try? FileManager.default.removeItem(at:dir)}
        let original=try DiskStore.bootstrap(in:dir)
        let updated=TimesheetDocument(shifts:[sample(9),sample(14)])
        try DiskStore.save(updated,in:dir,expectedBytes:original.bytes)
        XCTAssertEqual(try DiskStore.load(in:dir).document,updated)
        XCTAssertTrue(DiskStore.previousExists(in:dir))
    }
    func testRejectsStaleExternalChanges() throws {
        let dir=try temp();defer {try? FileManager.default.removeItem(at:dir)}
        let original=try DiskStore.bootstrap(in:dir)
        let change=TimesheetDocument(shifts:[sample()])
        let saved=try DiskStore.save(change,in:dir,expectedBytes:original.bytes)
        XCTAssertThrowsError(try DiskStore.save(TimesheetDocument(),in:dir,expectedBytes:original.bytes))
        XCTAssertEqual(try Data(contentsOf:DiskStore.workingFile(in:dir)),saved)
    }
    func testCorruptedPrimaryPreservesPreviousAndRefusesReset() throws {
        let dir=try temp();defer {try? FileManager.default.removeItem(at:dir)}
        let original=try DiskStore.bootstrap(in:dir)
        try DiskStore.save(TimesheetDocument(shifts:[sample()]),in:dir,expectedBytes:original.bytes)
        let old=try DiskStore.previousVersion(in:dir)
        try Data("broken file".utf8).write(to:DiskStore.workingFile(in:dir), options:.atomic)
        XCTAssertThrowsError(try DiskStore.bootstrap(in:dir))
        XCTAssertEqual(try DiskStore.previousVersion(in:dir),old)
        try FileManager.default.removeItem(at:DiskStore.workingFile(in:dir))
        XCTAssertThrowsError(try DiskStore.bootstrap(in:dir))
    }
    func testBackupRestoreReplacesFileSafely() throws {
        let dir=try temp();defer {try? FileManager.default.removeItem(at:dir)}
        let initial=try DiskStore.bootstrap(in:dir)
        let working=TimesheetDocument(shifts:[sample()])
        let bytes=try DiskStore.save(working,in:dir,expectedBytes:initial.bytes)
        let restore=TimesheetDocument(shifts:[sample(14)])
        try DiskStore.save(restore,in:dir,expectedBytes:bytes,allowReplacement:true)
        XCTAssertEqual(try DiskStore.load(in:dir).document,restore)
        XCTAssertEqual(try DiskStore.previousVersion(in:dir),working)
    }
}

final class AdditionalIntegrityTests: XCTestCase {
    private var utc: Calendar {
        var c=Calendar(identifier:.gregorian)
        c.timeZone=TimeZone(secondsFromGMT:0)!
        return c
    }
    func testMoreThanThousandRecordsAreIncludedWithoutRangeCutoff() throws {
        let cal=utc
        let first=cal.date(from:DateComponents(year:2026,month:1,day:1,hour:9))!
        let shifts=(0..<1005).map { index -> Shift in
            let start=first.addingTimeInterval(Double(index)*4*3600)
            return Shift(start:start,end:start.addingTimeInterval(3600))
        }
        let doc=TimesheetDocument(settings:JobSettings(hourlyRateCents:1500),shifts:shifts)
        try TimeMath.validate(doc)
        let week=TimeMath.weekTotals(doc,containing:first,calendar:cal)
        let end=cal.date(byAdding:.day,value:7,to:TimeMath.weekStart(containing:first,monday:false,calendar:cal))!
        let begin=TimeMath.weekStart(containing:first,monday:false,calendar:cal)
        let expected=shifts.filter { $0.start >= begin && $0.start < end }.count
        XCTAssertEqual(week.sessionCount,expected)
        XCTAssertEqual(week.workedMinutes,expected*60)
    }
    func testEditedThenDeletedShiftRecalculates() throws {
        let cal=utc
        let start=cal.date(from:DateComponents(year:2026,month:11,day:9,hour:9))!
        var shift=Shift(start:start,end:start.addingTimeInterval(3*3600))
        var doc=TimesheetDocument(settings:JobSettings(hourlyRateCents:1500),shifts:[shift])
        XCTAssertEqual(TimeMath.weekTotals(doc,containing:start,calendar:cal).workedMinutes,180)
        shift.end=start.addingTimeInterval(5*3600)
        doc.shifts[0]=shift
        try TimeMath.validate(doc)
        XCTAssertEqual(TimeMath.weekTotals(doc,containing:start,calendar:cal).workedMinutes,300)
        doc.shifts.removeAll()
        XCTAssertEqual(TimeMath.weekTotals(doc,containing:start,calendar:cal).workedMinutes,0)
    }
    func testLegacySpringForwardImpossibleTimeRejected() {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(identifier:"America/Chicago")!
        let backup="""
        {"version":1,"settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsOn":0,"overtimeAfterMinutes":0},
        "entries":[{"id":"bad","date":"2026-03-08","start":"02:30","end":"04:00","breakMinutes":0,"notes":""}]}
        """
        XCTAssertThrowsError(try JSONCodec.decode(Data(backup.utf8),calendar:calendar))
    }
    func testInvalidReplacementDoesNotClobberExistingFile() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("SH-\(UUID().uuidString)")
        defer{try? FileManager.default.removeItem(at:dir)}
        let first=try DiskStore.bootstrap(in:dir)
        let invalid=TimesheetDocument(settings:JobSettings(hourlyRateCents:-10))
        XCTAssertThrowsError(try DiskStore.save(invalid,in:dir,expectedBytes:first.bytes,allowReplacement:true))
        XCTAssertEqual(try DiskStore.load(in:dir).document,first.document)
    }
}

final class PeriodReportTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    private func d(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func session(_ start: Date, _ minutes: Int, notes: String = "") -> Shift {
        Shift(start: start, end: start.addingTimeInterval(Double(minutes * 60)), notes: notes)
    }
    private func document(_ shifts: [Shift], overtime: Bool = false, anchor: Date? = nil, rate: Int = 1500,
                          transactions: [FinancialTransaction] = []) -> TimesheetDocument {
        TimesheetDocument(settings: JobSettings(jobName: "Office", hourlyRateCents: rate, weekStartsMonday: true,
                                               overtimeAfter40Hours: overtime, payPeriodAnchor: anchor),
                          shifts: shifts, transactions: transactions)
    }
    private func report(_ doc: TimesheetDocument, _ kind: ReportPeriod, _ date: Date) -> PeriodTotals {
        TimeMath.report(doc, period: kind, containing: date, calendar: calendar)
    }
    func testDayIncludesEverySplitShift() throws {
        let payment = FinancialTransaction(day: LedgerDay(containing: d(2026,11,9), calendar: calendar),
                                           category: .paymentReceived, description: "Partial payment", amountCents: 2500)
        let doc = document([session(d(2026,11,9,9),180), session(d(2026,11,9,14),180), session(d(2026,11,10,9),120)],
                           transactions: [payment])
        try TimeMath.validate(doc)
        let r = report(doc,.day,d(2026,11,9,12))
        XCTAssertEqual(r.rows.count,2)
        XCTAssertEqual(r.workedMinutes,360)
        XCTAssertEqual(r.earnedCents,9000)
        XCTAssertEqual(r.receivedCents,2500)
        XCTAssertEqual(r.outstandingCents,6500)
    }
    func testMonthBoundarySplitsShiftsAndUsesHalfOpenRange() throws {
        let item = WorkBreak(start: d(2026,11,30,22,30), end: d(2026,11,30,23))
        let overnight = Shift(start: d(2026,11,30,22), end: d(2026,12,1,1), unpaidBreaks: [item])
        let doc = document([session(d(2026,10,31,23),180), session(d(2026,11,1,9),120),
                            overnight, session(d(2026,12,1,1),60)])
        try TimeMath.validate(doc)
        let r = report(doc,.month,d(2026,11,15))
        XCTAssertEqual(r.range.start,d(2026,11,1))
        XCTAssertEqual(r.range.end,d(2026,12,1))
        XCTAssertEqual(r.rows.count,3)
        XCTAssertEqual(r.rows.map(\.workedMinutes),[120,120,90])
        XCTAssertEqual(r.workedMinutes,330)
    }
    func testTwoWeekAnchorAndPreviousCycle() {
        let doc = document([],anchor:d(2026,11,9))
        let r = report(doc,.payPeriod,d(2026,11,20))
        XCTAssertEqual(r.range.start,d(2026,11,9))
        XCTAssertEqual(r.range.end,d(2026,11,23))
        let prev = report(doc,.payPeriod,d(2026,11,8))
        XCTAssertEqual(prev.range.start,d(2026,10,26))
        XCTAssertEqual(prev.range.end,d(2026,11,9))
        XCTAssertEqual(report(doc,.payPeriod,d(2026,11,23)).range.start,d(2026,11,23))
    }
    func testTwoWeekPeriodSpanningDSTUsesCalendarDays() {
        let doc = document([],anchor:d(2026,10,26))
        let r = report(doc,.payPeriod,d(2026,11,2))
        XCTAssertEqual(r.range.start,d(2026,10,26))
        XCTAssertEqual(r.range.end,d(2026,11,9))
        XCTAssertEqual(calendar.dateComponents([.day],from:r.range.start,to:r.range.end).day,14)
        XCTAssertEqual(r.range.duration,Double(14*24*3600 + 3600))
    }
    func testDayOvertimeIncludesEarlierDaysOfSameWeek() throws {
        let entries = (9...13).map { session(d(2026,11,$0,8),480) } + [session(d(2026,11,14,8),120)]
        let doc = document(entries,overtime:true)
        try TimeMath.validate(doc)
        let r = report(doc,.day,d(2026,11,14))
        XCTAssertEqual(r.regularMinutes,0)
        XCTAssertEqual(r.overtimeMinutes,120)
        XCTAssertEqual(r.earnedCents,4500)
    }
    func testMonthOvertimeAccountsForPreviousMonthWeekContext() {
        // Oct 26–31 and Nov 1 share a Monday-start workweek.
        let doc = document((26...30).map { session(d(2026,10,$0,8),480) } + [session(d(2026,11,1,8),120)],overtime:true)
        let r = report(doc,.month,d(2026,11,2))
        XCTAssertEqual(r.rows.count,1)
        XCTAssertEqual(r.overtimeMinutes,120)
        XCTAssertEqual(r.earnedCents,4500)
    }
    func testBiweeklyOvertimeResetsEachWorkweek() {
        let doc = document((9...14).map { session(d(2026,11,$0,8),480) } + (16...21).map { session(d(2026,11,$0,8),480) },overtime:true,anchor:d(2026,11,9))
        let r = report(doc,.payPeriod,d(2026,11,10))
        XCTAssertEqual(r.workedMinutes,5760)
        XCTAssertEqual(r.regularMinutes,4800)
        XCTAssertEqual(r.overtimeMinutes,960)
        XCTAssertEqual(r.earnedCents,156000)
    }
    func testWeeklyReportMatchesExistingEngineAndRoundsOnce() {
        let doc = document([session(d(2026,11,9,9),1),session(d(2026,11,9,14),1)],rate:1545)
        let r = report(doc,.week,d(2026,11,9))
        let previous = TimeMath.weekTotals(doc,containing:d(2026,11,9),calendar:calendar)
        XCTAssertEqual(r.earnedCents,52)
        XCTAssertEqual(r.earnedCents,previous.earnedCents)
        XCTAssertEqual(r.workedMinutes,previous.workedMinutes)
    }
    func testAnchorRoundTripAndOldBackupWithoutAnchor() throws {
        let doc = document([],anchor:d(2026,11,9))
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(doc)),doc)
        let legacy = #"{"schemaVersion":1,"settings":{"jobName":"Old","hourlyRateCents":1500,"weekStartsMonday":false,"overtimeAfter40Hours":false},"shifts":[]}"#
        XCTAssertNil(try JSONCodec.decode(Data(legacy.utf8)).settings.payPeriodAnchor)
    }
    func testCSVIncludesRowsAndEscapesUntrustedText() throws {
        var doc = document([session(d(2026,11,9,9),180,notes:"=1+1"),session(d(2026,11,9,14),180,notes:"quote, \"and\" newline\ntext")])
        doc.settings.jobName = "@unsafe"
        let r = report(doc,.week,d(2026,11,9))
        let csv = String(decoding:TimeMath.csvReport(doc,report:r,calendar:calendar),as:UTF8.self)
        XCTAssertTrue(csv.contains("\"'@unsafe\""))
        XCTAssertTrue(csv.contains("\"'=1+1\""))
        XCTAssertTrue(csv.contains("\"quote, \"\"and\"\" newline\ntext\""))
        XCTAssertTrue(csv.contains("360,360,0,15.00,90.00,0.00,0.00,0.00,0.00,90.00"))
    }
    func testCSVRoundingAllocationReconcilesToReportTotal() {
        let doc = document([session(d(2026,11,9,9),1),session(d(2026,11,9,14),1)],rate:1500)
        let r = report(doc,.week,d(2026,11,9))
        let csv = String(decoding:TimeMath.csvReport(doc,report:r,calendar:calendar),as:UTF8.self)
        let rows = csv.components(separatedBy: "\r\n").filter { $0.hasPrefix("Shift,") || $0.hasPrefix("Total,") }
        XCTAssertEqual(rows.count,3)
        XCTAssertTrue(rows[0].contains(",1,1,0,15.00,0.25,,,,,0.25,"))
        XCTAssertTrue(rows[2].contains(",2,2,0,15.00,0.50,0.00,0.00,0.00,0.00,0.50,"))
        let fractional = document([session(d(2026,11,9,9),1),session(d(2026,11,9,14),1)],rate:1530)
        let rr = report(fractional,.week,d(2026,11,9))
        let output = String(decoding:TimeMath.csvReport(fractional,report:rr,calendar:calendar),as:UTF8.self)
        let records = output.components(separatedBy: "\r\n").filter { $0.hasPrefix("Shift,") || $0.hasPrefix("Total,") }
        XCTAssertTrue(records[0].contains(",15.30,0.26,,,,,0.26,"))
        XCTAssertTrue(records[1].contains(",15.30,0.25,,,,,0.25,"))
        XCTAssertTrue(records[2].contains(",15.30,0.51,0.00,0.00,0.00,0.00,0.51,"))
    }
    func testEmptyReportHasZeroTotals() {
        let r = report(document([]),.month,d(2026,11,1))
        XCTAssertEqual(r.rows.count,0)
        XCTAssertEqual(r.earnedCents,0)
        XCTAssertEqual(r.workedMinutes,0)
    }
    func testNewReportIncludesRecordBeyondThousand() throws {
        let start = d(2026,1,1,8)
        let doc = document((0..<1005).map { session(start.addingTimeInterval(Double($0 * 4 * 3600)),60) })
        try TimeMath.validate(doc)
        let target = doc.shifts[1004].start
        let r = report(doc,.day,target)
        XCTAssertTrue(r.rows.contains { $0.shift.id == doc.shifts[1004].id })
    }
}
