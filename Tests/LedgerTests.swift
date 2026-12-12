import Foundation
import XCTest
@testable import SplitHoursLogic

final class LedgerTests: XCTestCase {
    private func calendar(_ zone: String = "America/Chicago") -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: zone)!
        return result
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
                      in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar()).date(from: DateComponents(year: year, month: month, day: day,
                                                               hour: hour, minute: minute))!
    }

    private func day(_ date: Date) -> LedgerDay {
        LedgerDay(containing: date, calendar: calendar())
    }

    private func transaction(_ category: TransactionCategory, _ cents: Int, on date: Date,
                             description: String = "Test transaction") -> FinancialTransaction {
        FinancialTransaction(day: day(date), category: category, description: description, amountCents: cents)
    }

    private func fixture(settings: JobSettings = JobSettings(), shifts: [Shift] = [],
                         dailyNotes: [DailyNote] = [], transactions: [FinancialTransaction] = [],
                         timeZone: TimeZone? = nil) -> TimesheetDocument {
        TimesheetDocument(settings: settings, shifts: shifts, dailyNotes: dailyNotes,
                          transactions: transactions, timeZone: timeZone ?? calendar().timeZone)
    }

    private func report(_ document: TimesheetDocument, _ period: ReportPeriod, _ date: Date) -> PeriodTotals {
        TimeMath.report(document, period: period, containing: date)
    }

    func testFridayNightUsesOneShiftAcrossTwoDays() throws {
        let friday = date(2026, 11, 6, 22)
        let saturday = date(2026, 11, 7, 2)
        let shift = Shift(start: friday, end: saturday)
        let document = fixture(shifts: [shift])
        try TimeMath.validate(document)

        let first = report(document, .day, friday)
        let second = report(document, .day, saturday)
        XCTAssertEqual(first.workedMinutes, 120)
        XCTAssertEqual(second.workedMinutes, 120)
        XCTAssertEqual(first.rows.first?.shift.id, shift.id)
        XCTAssertEqual(second.rows.first?.shift.id, shift.id)
        let week = TimeMath.weekTotals(document, containing: friday)
        XCTAssertEqual(week.workedMinutes, 240)
        XCTAssertEqual(week.sessionCount, 1)
        XCTAssertEqual(week.days.suffix(2).map(\.workedMinutes), [120, 120])
        XCTAssertEqual(document.shifts.count, 1)
    }

    func testWorkweekBoundaryResetsOvertimeWithinOneShift() throws {
        let fiveDays = (9...13).map {
            Shift(start: date(2026, 11, $0, 8), end: date(2026, 11, $0, 16))
        }
        let sunday = date(2026, 11, 15, 22)
        let monday = date(2026, 11, 16, 2)
        let last = Shift(start: sunday, end: monday)
        let settings = JobSettings(hourlyRateCents: 1200, weekStartsMonday: true, overtimeAfter40Hours: true)
        let document = fixture(settings: settings, shifts: fiveDays + [last])
        try TimeMath.validate(document)

        let previous = report(document, .day, sunday)
        XCTAssertEqual(previous.regularMinutes, 0)
        XCTAssertEqual(previous.overtimeMinutes, 120)
        XCTAssertEqual(previous.earnedCents, 3600)
        let next = report(document, .day, monday)
        XCTAssertEqual(next.regularMinutes, 120)
        XCTAssertEqual(next.overtimeMinutes, 0)
        XCTAssertEqual(next.earnedCents, 2400)
    }

    func testYearBoundaryAndExactMidnightDoNotDoubleCount() throws {
        let newYear = date(2027, 1, 1)
        let prior = date(2026, 12, 31, 22)
        let overnight = Shift(start: date(2026, 12, 31, 23), end: date(2027, 1, 1, 1))
        let document = fixture(shifts: [
            Shift(start: prior, end: overnight.start),
            overnight,
            Shift(start: overnight.end, end: date(2027, 1, 2))
        ])
        try TimeMath.validate(document)

        XCTAssertEqual(report(document, .month, prior).workedMinutes, 120)
        XCTAssertEqual(report(document, .month, newYear).workedMinutes, 1440)
        XCTAssertEqual(report(document, .day, date(2027, 1, 2)).workedMinutes, 0)
        XCTAssertEqual(report(document, .all, newYear).workedMinutes, 1560)
    }

    func testSpringForwardSlicesUseElapsedTime() throws {
        let start = date(2026, 3, 7, 22)
        let end = date(2026, 3, 8, 4)
        let shift = Shift(start: start, end: end)
        let document = fixture(shifts: [shift])
        try TimeMath.validate(document)

        XCTAssertEqual(report(document, .day, start).workedMinutes, 120)
        XCTAssertEqual(report(document, .day, end).workedMinutes, 180)
        XCTAssertEqual(report(document, .all, end).workedMinutes, 300)
    }

    func testFallBackIncludesBothOccurrencesAndSupportsTimedBreakBetweenThem() throws {
        let start = date(2026, 11, 1, 0, 30)
        let first = start.addingTimeInterval(3600)
        let second = first.addingTimeInterval(3600)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: first, calendar: calendar()), second)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: second, calendar: calendar()), first)
        XCTAssertNil(TimeMath.alternateOccurrence(of: start, calendar: calendar()))

        let item = WorkBreak(start: first, end: second)
        let shift = Shift(start: start, end: date(2026, 11, 1, 2, 30), unpaidBreaks: [item])
        let document = fixture(shifts: [shift])
        try TimeMath.validate(document)
        let result = report(document, .day, start)
        XCTAssertEqual(result.workedMinutes, 120)
        XCTAssertEqual(result.rows.first?.unpaidBreakMinutes, 60)
    }

    func testMidnightClockChangeUsesActualDayAndWeekStarts() throws {
        let brazil = calendar("America/Sao_Paulo")
        let start = date(2018, 11, 3, 22, in: brazil)
        let end = date(2018, 11, 4, 3, in: brazil)
        let document = fixture(shifts: [Shift(start: start, end: end)], timeZone: brazil.timeZone)
        try TimeMath.validate(document)

        let saturday = report(document, .week, start)
        let sunday = report(document, .week, end)
        XCTAssertEqual(saturday.range.end, sunday.range.start)
        XCTAssertEqual(brazil.component(.hour, from: sunday.range.start), 1)
        XCTAssertEqual(saturday.workedMinutes, 120)
        XCTAssertEqual(sunday.workedMinutes, 120)
    }

    func testTimedBreaksAllocateAcrossMidnightAndReconcileToShift() throws {
        let start = date(2026, 11, 6, 22)
        let end = date(2026, 11, 7, 3)
        let breaks = [
            WorkBreak(start: date(2026, 11, 6, 23, 45), end: date(2026, 11, 7, 0, 15)),
            WorkBreak(start: date(2026, 11, 7, 1), end: date(2026, 11, 7, 1, 25))
        ]
        let shift = Shift(start: start, end: end, unpaidBreaks: breaks)
        let document = fixture(shifts: [shift])
        try TimeMath.validate(document)
        let first = report(document, .day, start)
        let second = report(document, .day, end)
        XCTAssertEqual(first.rows.first?.unpaidBreakMinutes, 15)
        XCTAssertEqual(second.rows.first?.unpaidBreakMinutes, 40)
        XCTAssertEqual(first.workedMinutes, 105)
        XCTAssertEqual(second.workedMinutes, 140)
        XCTAssertEqual(first.workedMinutes + second.workedMinutes, TimeMath.minutes(for: shift))
    }

    func testRejectsOverlappingOutsideAndZeroLengthBreaks() {
        let start = date(2026, 11, 9, 9)
        let ten = date(2026, 11, 9, 10)
        let eleven = date(2026, 11, 9, 11)
        let end = date(2026, 11, 9, 12)
        let duplicate = UUID()
        let invalidBreaks = [
            [WorkBreak(start: start, end: eleven), WorkBreak(start: ten, end: end)],
            [WorkBreak(start: start.addingTimeInterval(-60), end: ten)],
            [WorkBreak(start: eleven, end: end.addingTimeInterval(60))],
            [WorkBreak(start: ten, end: ten)],
            [WorkBreak(start: start, end: end)],
            [WorkBreak(id: duplicate, start: start, end: ten), WorkBreak(id: duplicate, start: ten, end: eleven)]
        ]
        for breaks in invalidBreaks {
            XCTAssertThrowsError(try TimeMath.validate(Shift(start: start, end: end, unpaidBreaks: breaks)))
        }
        XCTAssertNoThrow(try TimeMath.validate(Shift(start: start, end: end,
                                                    unpaidBreaks: [WorkBreak(start: start, end: ten),
                                                                   WorkBreak(start: ten, end: eleven)])))
    }

    func testUntimedLegacyBreakIsDeductedOnceWithoutAssigningItToADay() throws {
        let start = date(2026, 11, 6, 22)
        let end = date(2026, 11, 7, 2)
        let shift = Shift(start: start, end: end, legacyBreakMinutes: 30)
        let document = fixture(settings: JobSettings(hourlyRateCents: 1200), shifts: [shift])
        try TimeMath.validate(document)

        for date in [start, end] {
            let partial = report(document, .day, date)
            XCTAssertEqual(partial.workedMinutes, 120)
            XCTAssertEqual(partial.pendingBreakMinutes, 30)
            XCTAssertEqual(partial.rows.first?.unpaidBreakMinutes, 0)
        }
        let whole = report(document, .week, start)
        XCTAssertEqual(whole.workedMinutes, 210)
        XCTAssertEqual(whole.earnedCents, 4200)
        XCTAssertEqual(whole.pendingBreakMinutes, 0)
        XCTAssertEqual(whole.rows.first?.unpaidBreakMinutes, 30)
        XCTAssertEqual(whole.slices.map(\.pendingBreakMinutes), [30, 30])
    }

    func testLegacyOvernightOvertimeUsesKnownSameWeekNetAndFlagsPartialReport() throws {
        let start = date(2026, 11, 13, 22)
        let end = date(2026, 11, 14, 2)
        let earlier = (8...12).map { Shift(start: date(2026, 11, $0, 8), end: date(2026, 11, $0, 16)) }
        let shift = Shift(start: start, end: end, legacyBreakMinutes: 30)
        let settings = JobSettings(hourlyRateCents: 1200, overtimeAfter40Hours: true)
        let document = fixture(settings: settings, shifts: earlier + [shift])
        try TimeMath.validate(document)

        let week = report(document, .week, start)
        XCTAssertEqual(week.overtimeMinutes, 210)
        XCTAssertFalse(week.hasUnresolvedOvertime)
        let day = report(document, .day, end)
        XCTAssertTrue(day.hasUnresolvedOvertime)
        XCTAssertEqual(day.overtimeMinutes, 0)
        XCTAssertEqual(day.pendingBreakMinutes, 30)
    }

    func testCrossWorkweekLegacyBreakDoesNotGuessOvertime() throws {
        let start = date(2026, 11, 7, 22)
        let end = date(2026, 11, 8, 2)
        let earlier = (1...5).map { Shift(start: date(2026, 11, $0, 8), end: date(2026, 11, $0, 16)) }
        let shift = Shift(start: start, end: end, legacyBreakMinutes: 30)
        let settings = JobSettings(hourlyRateCents: 1200, overtimeAfter40Hours: true)
        let document = fixture(settings: settings, shifts: earlier + [shift])
        try TimeMath.validate(document)

        let all = report(document, .all, start)
        XCTAssertEqual(all.workedMinutes, 2610)
        XCTAssertEqual(all.pendingBreakMinutes, 0)
        XCTAssertTrue(all.hasUnresolvedOvertime)
        XCTAssertEqual(all.earnedCents, 52200)
        let next = report(document, .week, end)
        XCTAssertEqual(next.pendingBreakMinutes, 30)
        XCTAssertFalse(next.hasUnresolvedOvertime)
    }

    func testConfirmedOvertimeBeforeUnplacedBreakRemainsCredited() throws {
        let earlier = (1...5).map { Shift(start: date(2026, 11, $0, 8), end: date(2026, 11, $0, 16)) }
        let confirmed = Shift(start: date(2026, 11, 7, 9), end: date(2026, 11, 7, 10))
        let ambiguous = Shift(start: date(2026, 11, 7, 22), end: date(2026, 11, 8, 2), legacyBreakMinutes: 30)
        let settings = JobSettings(hourlyRateCents: 1200, overtimeAfter40Hours: true)
        let document = fixture(settings: settings, shifts: earlier + [confirmed, ambiguous])
        try TimeMath.validate(document)

        let result = report(document, .all, confirmed.start)
        XCTAssertEqual(result.overtimeMinutes, 60)
        XCTAssertTrue(result.hasUnresolvedOvertime)
        XCTAssertEqual(result.earnedCents, 54000)
    }

    func testFractionalElapsedTimeRoundTripAndCalendarReconciliation() throws {
        let midnight = date(2026, 11, 7)
        let start = midnight.addingTimeInterval(-30.25)
        let end = midnight.addingTimeInterval(30.125)
        let shift = Shift(start: start, end: end)
        let document = fixture(shifts: [shift])
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document)), document)
        XCTAssertEqual(report(document, .day, start).workedMinutes, 1)
        XCTAssertEqual(report(document, .day, end).workedMinutes, 0)
        XCTAssertEqual(TimeMath.minutes(for: shift), 1)
    }

    func testDailyNoteCanBeEditedAndSurvivesRemovingAllShifts() throws {
        let start = date(2026, 11, 9, 9)
        let key = day(start)
        var document = fixture(shifts: [Shift(start: start, end: date(2026, 11, 9, 12))])
        document.upsert(DailyNote(day: key, text: "Inventory"))
        document.upsert(DailyNote(day: key, text: "Inventory checked"))
        XCTAssertEqual(document.dailyNotes.count, 1)
        XCTAssertEqual(report(document, .day, start).workedMinutes, 180)

        try document.deleteShift(id: document.shifts[0].id)
        let restored = try JSONCodec.decode(JSONCodec.encode(document))
        XCTAssertEqual(restored.dailyNote(for: key)?.text, "Inventory checked")
        XCTAssertEqual(report(restored, .day, start).dailyNotes, restored.dailyNotes)
        XCTAssertEqual(report(restored, .day, start).workedMinutes, 0)
        XCTAssertEqual(report(restored, .day, start).outstandingCents, 0)

        try document.deleteDailyNote(for: key)
        XCTAssertTrue(document.dailyNotes.isEmpty)
        XCTAssertThrowsError(try document.deleteDailyNote(for: key))
    }

    func testInvalidAndDuplicateDailyNotesAreRejected() throws {
        let key = try LedgerDay(isoDate: "2024-02-29")
        let note = DailyNote(day: key, text: "Checked")
        XCTAssertThrowsError(try LedgerDay(isoDate: "2026-02-29"))
        XCTAssertThrowsError(try LedgerDay(isoDate: "2024-2-29"))
        XCTAssertThrowsError(try TimeMath.validate(fixture(dailyNotes: [note, note])))
        XCTAssertThrowsError(try TimeMath.validate(fixture(dailyNotes: [DailyNote(day: key, text: "   ")])))
    }

    func testFinancialCategoriesAndOverpaymentUseExactCents() throws {
        let start = date(2026, 11, 9, 9)
        let shift = Shift(start: start, end: start.addingTimeInterval(60))
        let entries = [
            transaction(.additionalCompensation, 101, on: start, description: "Bonus"),
            transaction(.reimbursableExpense, 103, on: start, description: "Shipping labels"),
            transaction(.nonReimbursableExpense, 201, on: start, description: "Gas"),
            transaction(.paymentReceived, 120, on: start),
            transaction(.paymentReceived, 111, on: start)
        ]
        let document = fixture(settings: JobSettings(hourlyRateCents: 1530), shifts: [shift], transactions: entries)
        let result = report(document, .all, start)
        XCTAssertEqual(result.workedMinutes, 1)
        XCTAssertEqual(result.financial.wagesEarnedCents, 26)
        XCTAssertEqual(result.financial.additionalCompensationCents, 101)
        XCTAssertEqual(result.financial.reimbursableExpensesCents, 103)
        XCTAssertEqual(result.financial.nonReimbursableExpensesCents, 201)
        XCTAssertEqual(result.financial.paymentsReceivedCents, 231)
        XCTAssertEqual(result.outstandingCents, -1)
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document)), document)
    }

    func testTransactionEditAndDeletionAreIndependentOfWork() throws {
        let start = date(2026, 11, 9, 9)
        let shift = Shift(start: start, end: date(2026, 11, 9, 10))
        var document = fixture(settings: JobSettings(hourlyRateCents: 1500), shifts: [shift])
        var entry = transaction(.paymentReceived, 500, on: start)
        document.upsert(entry)
        XCTAssertEqual(report(document, .day, start).outstandingCents, 1000)
        entry.category = .reimbursableExpense
        entry.amountCents = 750
        entry.notes = "Corrected amount and category"
        document.upsert(entry)
        XCTAssertEqual(document.transactions, [entry])
        XCTAssertEqual(report(document, .day, start).outstandingCents, 2250)

        try document.deleteTransaction(id: entry.id)
        XCTAssertTrue(document.transactions.isEmpty)
        XCTAssertThrowsError(try document.deleteTransaction(id: entry.id))
        XCTAssertEqual(report(document, .day, start).workedMinutes, 60)
        XCTAssertEqual(report(document, .day, start).outstandingCents, 1500)
    }

    func testCivilDatesStayFixedWhenReportTimeZoneChanges() throws {
        let start = date(2026, 11, 30, 23)
        let shift = Shift(start: start, end: date(2026, 12, 1, 1))
        let payment = transaction(.paymentReceived, 500, on: start)
        let note = DailyNote(day: day(start), text: "November note")
        let document = fixture(shifts: [shift], dailyNotes: [note], transactions: [payment])
        let tokyo = calendar("Asia/Tokyo")
        let novemberInTokyo = date(2026, 11, 30, 12, in: tokyo)
        let traveled = try JSONCodec.decode(JSONCodec.encode(document), calendar: tokyo)
        let november = report(traveled, .month, novemberInTokyo)
        XCTAssertEqual(november.workedMinutes, 60)
        XCTAssertEqual(november.receivedCents, 500)
        XCTAssertEqual(november.dailyNotes, [note])

        let december = report(traveled, .month, shift.end)
        XCTAssertEqual(december.workedMinutes, 60)
        XCTAssertEqual(december.receivedCents, 0)
        XCTAssertTrue(december.dailyNotes.isEmpty)
    }

    func testSkippedCivilDateIsNotCountedInPreviousDaysReport() throws {
        let samoa = calendar("Pacific/Apia")
        let start = date(2011, 12, 29, in: samoa)
        let civilDate = try LedgerDay(isoDate: "2011-12-30")
        let payment = FinancialTransaction(day: civilDate, category: .paymentReceived,
                                           description: "Payment elsewhere", amountCents: 1000)
        let document = fixture(transactions: [payment], timeZone: samoa.timeZone)
        XCTAssertEqual(report(document, .day, start).receivedCents, 0)
        XCTAssertEqual(report(document, .month, start).receivedCents, 1000)
    }

    func testLedgerValidationRejectsDuplicateInvalidAndFractionalTransactions() throws {
        let start = date(2026, 11, 9)
        let entry = transaction(.additionalCompensation, 100, on: start)
        let duplicate = fixture(transactions: [entry, entry])
        let negative = fixture(transactions: [transaction(.paymentReceived, -1, on: start)])
        let missingDescription = fixture(transactions: [
            transaction(.reimbursableExpense, 100, on: start, description: "")
        ])
        for invalid in [duplicate, negative, missingDescription] {
            XCTAssertThrowsError(try JSONCodec.encode(invalid))
        }

        let valid = try JSONCodec.encode(fixture(transactions: [entry]))
        let fractional = String(decoding: valid, as: UTF8.self)
            .replacingOccurrences(of: "\"amountCents\" : 100", with: "\"amountCents\" : 100.5")
        XCTAssertThrowsError(try JSONCodec.decode(Data(fractional.utf8)))
    }

    func testCSVContainsEveryRecordTypeAndReconcilesFinancialAndTimeTotals() throws {
        let start = date(2026, 11, 6, 22)
        let end = date(2026, 11, 7, 2)
        let item = WorkBreak(start: date(2026, 11, 6, 23, 50), end: date(2026, 11, 7, 0, 10))
        let shift = Shift(start: start, end: end, unpaidBreaks: [item], notes: "Legacy annotation")
        let note = DailyNote(day: day(start), text: "Line 1\r\nLine 2")
        let transactions = [
            transaction(.paymentReceived, 100, on: end),
            transaction(.additionalCompensation, 200, on: end, description: "=1+1"),
            transaction(.reimbursableExpense, 300, on: end),
            transaction(.nonReimbursableExpense, 400, on: end)
        ]
        let document = fixture(settings: JobSettings(hourlyRateCents: 1200),
                                         shifts: [shift], dailyNotes: [note], transactions: transactions)
        let result = report(document, .all, start)
        let csv = String(decoding: TimeMath.csvReport(document, report: result), as: UTF8.self)
        let lines = csv.components(separatedBy: "\r\n")
        let shiftLines = lines.filter { $0.hasPrefix("Shift,") }
        XCTAssertEqual(shiftLines.count, 2)
        XCTAssertTrue(shiftLines.allSatisfy { $0.contains(shift.id.uuidString) })
        XCTAssertEqual(lines.filter { $0.hasPrefix("Timed break,") && $0.contains(item.id.uuidString) }.count, 1)
        XCTAssertTrue(csv.contains("\"Line 1\r\nLine 2\""))
        XCTAssertTrue(csv.contains("\"'=1+1\""))
        for transaction in transactions {
            XCTAssertTrue(lines.contains { $0.hasPrefix("Transaction,") && $0.contains(transaction.id.uuidString) })
        }
        let total = try XCTUnwrap(lines.first { $0.hasPrefix("Total,") })
        XCTAssertTrue(total.contains("20,,0,220,220,0,12.00,44.00,1.00,2.00,3.00,4.00,48.00"))
        XCTAssertEqual(result.outstandingCents, 4800)
        XCTAssertEqual(result.rows.reduce(0) { $0 + $1.workedMinutes }, TimeMath.minutes(for: shift))
    }

    func testLargeCollectionRoundTripsAndReconcilesAcrossReports() throws {
        let start = date(2020, 1, 1, 9)
        let count = 2_500
        let shifts = (0..<count).map { index -> Shift in
            let start = start.addingTimeInterval(Double(index * 4 * 3600))
            return Shift(start: start, end: start.addingTimeInterval(1800))
        }
        let transactions = shifts.map { transaction(.paymentReceived, 101, on: $0.start) }
        let days = Set(shifts.map { day($0.start) })
        let document = fixture(settings: JobSettings(hourlyRateCents: 1200),
                                         shifts: shifts,
                                         dailyNotes: days.sorted().map { DailyNote(day: $0, text: "Work log") },
                                         transactions: transactions)
        let restored = try JSONCodec.decode(JSONCodec.encode(document))
        XCTAssertEqual(document, restored)
        let result = report(restored, .all, start)
        XCTAssertEqual(result.workedMinutes, count * 30)
        XCTAssertEqual(result.shiftCount, count)
        XCTAssertEqual(result.receivedCents, count * 101)
        XCTAssertEqual(result.outstandingCents, count * 499)
        XCTAssertEqual(result.dailyNotes.count, days.count)
        let monthDates = Set(shifts.map { calendar().dateInterval(of: .month, for: $0.start)!.start })
        let monthly = monthDates.map { report(restored, .month, $0) }
        XCTAssertEqual(monthly.reduce(0) { $0 + $1.workedMinutes }, result.workedMinutes)
        XCTAssertEqual(monthly.reduce(0) { $0 + $1.outstandingCents }, result.outstandingCents)
    }
}
