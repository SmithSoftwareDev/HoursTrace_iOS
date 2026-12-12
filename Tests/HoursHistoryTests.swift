import Foundation
import XCTest
@testable import SplitHoursLogic

final class HoursHistoryTests: XCTestCase {
    private let chicago = TimeZone(identifier: "America/Chicago")!

    private func instant(_ timestamp: String) throws -> Date {
        try Date.ISO8601FormatStyle().parse(timestamp)
    }

    func testSplitShiftsAndOvernightSlicesSortIntoLedgerDays() throws {
        let morning = Shift(start: try instant("2026-11-07T15:00:00Z"), end: try instant("2026-11-07T17:00:00Z"))
        let overnight = Shift(start: try instant("2026-11-08T04:00:00Z"), end: try instant("2026-11-08T08:00:00Z"),
                              unpaidBreaks: [WorkBreak(start: try instant("2026-11-08T05:45:00Z"),
                                                       end: try instant("2026-11-08T06:15:00Z"))])
        let saturday = try LedgerDay(isoDate: "2026-11-07")
        let sunday = try LedgerDay(isoDate: "2026-11-08")
        let note = DailyNote(day: saturday, text: "Synthetic daily note")
        let document = TimesheetDocument(shifts: [overnight, morning], dailyNotes: [note], timeZone: chicago)

        let days = TimeMath.hoursHistory(document)
        XCTAssertEqual(days.map(\.day), [sunday, saturday])
        XCTAssertEqual(days.map(\.workedMinutes), [105, 225])
        XCTAssertEqual(days[0].slices.map(\.id), [overnight.id])
        XCTAssertEqual(days[1].slices.map(\.id), [morning.id, overnight.id])
        XCTAssertEqual(days[1].note, note)
        XCTAssertEqual(days[0].slices[0].shift, days[1].slices[1].shift)
        XCTAssertEqual(document.shifts.count, 2)
        for day in days {
            let date = try XCTUnwrap(day.day.start(in: document.calendar))
            XCTAssertEqual(day.workedMinutes, TimeMath.report(document, period: .day, containing: date).workedMinutes)
        }
    }

    func testDeletingLastShiftLeavesAnEditableNoteOnlyDay() throws {
        let shift = Shift(start: try instant("2026-11-07T15:00:00Z"), end: try instant("2026-11-07T17:00:00Z"))
        let day = try LedgerDay(isoDate: "2026-11-07")
        let note = DailyNote(day: day, text: "Independent note")
        var document = TimesheetDocument(shifts: [shift], dailyNotes: [note], timeZone: chicago)
        try document.deleteShift(id: shift.id)
        let entry = try XCTUnwrap(TimeMath.hoursHistory(document).first)
        XCTAssertEqual(entry.day, day)
        XCTAssertEqual(entry.note, note)
        XCTAssertEqual(entry.workedMinutes, 0)
        XCTAssertTrue(entry.slices.isEmpty)
        document.upsert(DailyNote(day: day, text: "Revised note"))
        XCTAssertEqual(TimeMath.hoursHistory(document).first?.note?.text, "Revised note")
        try document.deleteDailyNote(for: day)
        XCTAssertTrue(TimeMath.hoursHistory(document).isEmpty)
    }

    func testHistoryRetainsNoteForCivilDateSkippedByLedgerZone() throws {
        let skipped = try LedgerDay(isoDate: "2011-12-30")
        let note = DailyNote(day: skipped, text: "Imported civil date")
        let document = TimesheetDocument(dailyNotes: [note], timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        XCTAssertNil(skipped.start(in: document.calendar))
        XCTAssertEqual(TimeMath.hoursHistory(document).first?.note, note)
        XCTAssertEqual(TimeMath.hoursHistory(document).first?.day, skipped)
    }

    func testHistoryPreservesUnknownBreakAllocationInTheDailyTotals() throws {
        let shift = Shift(start: try instant("2026-11-08T04:00:00Z"), end: try instant("2026-11-08T08:00:00Z"),
                          legacyBreakMinutes: 30)
        let document = TimesheetDocument(shifts: [shift], timeZone: chicago)
        let days = TimeMath.hoursHistory(document)
        XCTAssertEqual(days.map(\.workedMinutes), [120, 120])
        XCTAssertEqual(days.map(\.pendingBreakMinutes), [30, 30])
        XCTAssertEqual(TimeMath.report(document, period: .all, containing: shift.start).workedMinutes, 210)
    }

    func testOvernightShortcutRejectsSkippedClockTimeAndKeepsRepeatedOccurrenceSelectable() throws {
        let calendar = TimesheetDocument(timeZone: chicago).calendar
        let beforeSpring = try instant("2026-03-08T04:00:00Z") // Saturday 22:00 CST
        let twoThirty = try instant("2026-03-07T08:30:00Z") // Saturday 02:30 CST
        XCTAssertNil(TimeMath.overnightEnd(start: beforeSpring, end: twoThirty, calendar: calendar))
        let afterSpringGap = try instant("2026-03-08T08:30:00Z") // Sunday 03:30 CDT
        XCTAssertEqual(TimeMath.overnightEnd(start: beforeSpring, end: twoThirty + 3600, calendar: calendar),
                       afterSpringGap)

        let beforeFall = try instant("2026-11-01T03:00:00Z") // Saturday 22:00 CDT
        let oneThirty = try instant("2026-10-31T06:30:00Z")
        let first = try instant("2026-11-01T06:30:00Z")
        let second = try instant("2026-11-01T07:30:00Z")
        let shortcut = try XCTUnwrap(TimeMath.overnightEnd(start: beforeFall, end: oneThirty, calendar: calendar))
        XCTAssertEqual(shortcut, first)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: shortcut, calendar: calendar), second)
    }
}
