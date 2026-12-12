import Foundation
import XCTest
@testable import SplitHoursLogic

final class HistoricalStabilityTests: XCTestCase {
    private let chicago = TimeZone(identifier: "America/Chicago")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private func instant(_ timestamp: String) throws -> Date {
        try Date.ISO8601FormatStyle().parse(timestamp)
    }

    private func report(_ document: TimesheetDocument, _ period: ReportPeriod, _ date: Date) -> PeriodTotals {
        TimeMath.report(document, period: period, containing: date)
    }

    func testDeviceZoneChangeAfterSaveKeepsOvernightDailyAndWeeklyBuckets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let created = try DiskStore.bootstrap(in: directory, calendar: calendar(chicago))
        var document = created.document
        let start = try instant("2026-11-08T04:00:00Z") // Saturday 22:00 in Chicago
        let midnight = try instant("2026-11-08T06:00:00Z")
        let end = try instant("2026-11-08T08:00:00Z")
        document.upsert(Shift(start: start, end: end))
        let saturday = LedgerDay(containing: start, calendar: document.calendar)
        document.upsert(DailyNote(day: saturday, text: "Synthetic weekend note"))
        try DiskStore.save(document, in: directory, expectedBytes: created.bytes)

        let reopened = try DiskStore.bootstrap(in: directory, calendar: calendar(tokyo)).document
        XCTAssertEqual(reopened.ledgerTimeZone.identifier, chicago.identifier)
        XCTAssertEqual(reopened.ledgerTimeZone.source, .deviceAtCreation)
        for period in [ReportPeriod.day, .week] {
            XCTAssertEqual(report(reopened, period, start), report(document, period, start))
            XCTAssertEqual(report(reopened, period, midnight), report(document, period, midnight))
            XCTAssertEqual(report(reopened, period, start).workedMinutes, 120)
            XCTAssertEqual(report(reopened, period, midnight).workedMinutes, 120)
        }
        XCTAssertEqual(report(reopened, .day, start).dailyNotes.first?.day, saturday)
        XCTAssertEqual(report(reopened, .all, start).shiftCount, 1)
    }

    func testLedgerZonePreservesSpringAndFallElapsedTimeAfterTravel() throws {
        let spring = try instant("2026-03-08T07:30:00Z") // 01:30 CST
        let fall = try instant("2026-11-01T06:30:00Z") // first 01:30 CDT
        let document = TimesheetDocument(shifts: [
            Shift(start: spring, end: try instant("2026-03-08T08:30:00Z")), // 03:30 CDT
            Shift(start: fall, end: try instant("2026-11-01T07:30:00Z")) // second 01:30 CST
        ], timeZone: chicago)
        let restored = try JSONCodec.decode(JSONCodec.encode(document), calendar: calendar(tokyo))
        XCTAssertEqual(report(restored, .day, spring).workedMinutes, 60)
        XCTAssertEqual(report(restored, .day, fall).workedMinutes, 60)
        XCTAssertEqual(TimeMath.alternateOccurrence(of: fall, calendar: restored.calendar),
                       restored.shifts.last?.end)
        let csv = String(decoding: TimeMath.csvReport(restored, report: report(restored, .all, spring)), as: UTF8.self)
        XCTAssertTrue(csv.contains("2026-11-01T01:30:00.000-05:00"))
        XCTAssertTrue(csv.contains("2026-11-01T01:30:00.000-06:00"))
        XCTAssertTrue(csv.contains(chicago.identifier))
    }

    func testDefaultRateAppliesOnEntryAndOrdinaryEditKeepsRecordedRate() throws {
        let start = try instant("2026-08-01T15:00:00Z")
        let original = Shift(start: start, end: start + 3600)
        var document = TimesheetDocument(settings: JobSettings(hourlyRateCents: 1500), timeZone: chicago)
        document.upsert(original)
        document.settings.hourlyRateCents = 2200
        document.upsert(Shift(start: start + 7200, end: start + 10800))
        var edited = original
        edited.notes = "Corrected annotation"
        document.upsert(edited)

        XCTAssertEqual(document.shifts.compactMap(\.hourlyRate), [ShiftRate(cents: 1500), ShiftRate(cents: 2200)])
        XCTAssertEqual(report(document, .all, start).earnedCents, 3700)
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document)).shifts, document.shifts)
    }

    func testExplicitHistoricalRateChangeRepricesOnlyThatShift() throws {
        let start = try instant("2026-08-01T15:00:00Z")
        let original = Shift(start: start, end: start + 3600,
                             hourlyRate: ShiftRate(cents: 1500, source: .legacyEstimate))
        let peer = Shift(start: start + 3600, end: start + 7200, hourlyRate: ShiftRate(cents: 2100))
        var document = TimesheetDocument(shifts: [original, peer], timeZone: chicago)
        var edited = original
        XCTAssertThrowsError(try edited.setHourlyRate(-1))
        XCTAssertTrue(report(document, .all, start).usesLegacyRates)
        try edited.setHourlyRate(1800)
        document.upsert(edited)
        let result = report(document, .all, start)
        XCTAssertFalse(result.usesLegacyRates)
        XCTAssertEqual(result.earnedCents, 3900)
        XCTAssertEqual(document.shifts[0].id, original.id)
        XCTAssertEqual(document.shifts[1], peer)
        XCTAssertEqual(document.settings.hourlyRateCents, 0)
    }

    func testMixedRatesPriceOvertimeAndAllTransactionCategories() throws {
        let monday = try instant("2026-08-03T14:00:00Z")
        let regular = (0..<5).map { day -> Shift in
            let start = monday + Double(day * 86400)
            return Shift(start: start, end: start + 8 * 3600, hourlyRate: ShiftRate(cents: 1500))
        }
        let saturday = monday + 5 * 86400
        let overtime = Shift(start: saturday, end: saturday + 5400, hourlyRate: ShiftRate(cents: 2000))
        let settings = JobSettings(hourlyRateCents: 9999, overtimeAfter40Hours: true)
        let day = LedgerDay(containing: saturday, calendar: calendar(chicago))
        let amounts = [100_000, 1, 19, 1500]
        let transactions = zip(TransactionCategory.allCases, amounts).map {
            FinancialTransaction(day: day, category: $0.0, description: $0.0.rawValue, amountCents: $0.1)
        }
        let document = TimesheetDocument(settings: settings, shifts: regular + [overtime],
                                         transactions: transactions, timeZone: chicago)
        let all = report(document, .all, saturday)
        XCTAssertEqual(all.regularMinutes, 2400)
        XCTAssertEqual(all.overtimeMinutes, 90)
        XCTAssertEqual(all.earnedCents, 64_500)
        XCTAssertEqual(all.financial.nonReimbursableExpensesCents, 1500)
        XCTAssertEqual(all.outstandingCents, -35_480)
        XCTAssertEqual(report(document, .day, saturday).earnedCents, 4500)
    }

    func testCSVReconcilesMixedRatesAndNamesTheBalanceScope() throws {
        let start = try instant("2026-08-01T15:00:00Z")
        let legacy = Shift(start: start, end: start + 60,
                           hourlyRate: ShiftRate(cents: 1501, source: .legacyEstimate))
        let recorded = Shift(start: start + 86400, end: start + 86460, hourlyRate: ShiftRate(cents: 1530))
        let note = DailyNote(day: LedgerDay(containing: start, calendar: calendar(chicago)), text: "Synthetic note")
        let payment = FinancialTransaction(day: note.day, category: .paymentReceived,
                                           description: "Synthetic payment", amountCents: 2)
        let breakStart = start + 86460
        let workBreak = WorkBreak(start: breakStart, end: breakStart + 60)
        let withBreak = Shift(id: recorded.id, start: recorded.start, end: breakStart + 60,
                              unpaidBreaks: [workBreak], hourlyRate: recorded.hourlyRate)
        let document = TimesheetDocument(shifts: [legacy, withBreak], dailyNotes: [note],
                                         transactions: [payment], timeZone: chicago)
        let all = report(document, .all, start)
        XCTAssertEqual(all.earnedCents, 51)
        XCTAssertEqual(all.outstandingCents, 49)
        let day = report(document, .day, start)
        XCTAssertEqual(day.earnedCents + report(document, .day, recorded.start).earnedCents, 51)
        // This report differs from the sum of the two separately rounded day reports.
        let twoHalfCents = TimesheetDocument(shifts: [
            Shift(start: legacy.start, end: legacy.end, hourlyRate: ShiftRate(cents: 1530)), withBreak
        ], timeZone: chicago)
        XCTAssertEqual(report(twoHalfCents, .all, start).earnedCents, 51)
        XCTAssertEqual(report(twoHalfCents, .day, start).earnedCents + report(twoHalfCents, .day, recorded.start).earnedCents, 52)

        func records(_ report: PeriodTotals) -> [[String: String]] {
            let csv = String(decoding: TimeMath.csvReport(document, report: report), as: UTF8.self)
            let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
            let header = lines[0].components(separatedBy: ",")
            return lines.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(header, $0.components(separatedBy: ","))) }
        }
        let rows = records(all)
        XCTAssertEqual(rows.compactMap { $0["Record type"] }, ["Shift", "Shift", "Timed break", "Daily note", "Transaction", "Total"])
        XCTAssertEqual(rows[0]["Hourly rate USD"], "15.01")
        XCTAssertEqual(rows[0]["Rate source"], "legacyEstimate")
        XCTAssertEqual(rows[1]["Hourly rate USD"], "15.30")
        XCTAssertEqual(rows[1]["Rate source"], "recorded")
        XCTAssertEqual(rows[2]["Record ID"], workBreak.id.uuidString)
        XCTAssertEqual(rows[3]["Notes"], note.text)
        XCTAssertEqual(rows[4]["Record ID"], payment.id.uuidString)
        XCTAssertEqual(rows[5]["Hourly rate USD"], "")
        XCTAssertEqual(rows[5]["Balance USD"], "0.49")
        XCTAssertEqual(rows[5]["Balance scope"], "All records")
        XCTAssertEqual(rows[5]["Ledger time zone"], chicago.identifier)
        XCTAssertEqual(rows[5]["Ledger time zone source"], "deviceAtCreation")
        XCTAssertEqual(records(day).last?["Balance scope"], "Period only")
        XCTAssertEqual(try JSONCodec.decode(JSONCodec.encode(document), calendar: calendar(tokyo)), document)
    }

    private func schema2Fixture(_ document: TimesheetDocument) throws -> Data {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCodec.encode(document)) as? [String: Any])
        root["schemaVersion"] = 2
        root.removeValue(forKey: "ledgerTimeZone")
        let shifts = try XCTUnwrap(root["shifts"] as? [[String: Any]])
        root["shifts"] = shifts.map { fields in
            var fields = fields
            fields.removeValue(forKey: "hourlyRate")
            return fields
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    func testSchema2MigrationPinsZoneAndLegacyEstimatesWithoutChangingRecords() throws {
        let start = try instant("2026-08-01T15:00:00Z")
        let shift = Shift(start: start, end: start + 3600, unpaidBreaks: [
            WorkBreak(start: start + 1200, end: start + 1800)
        ], notes: "Preserve this annotation")
        let note = DailyNote(day: LedgerDay(containing: start, calendar: calendar(chicago)), text: "Day")
        let payment = FinancialTransaction(day: note.day, category: .paymentReceived, description: "Imported advance",
                                           amountCents: 800, legacyShiftID: shift.id)
        let settings = JobSettings(hourlyRateCents: 1800, weekStartsMonday: true, payPeriodAnchor: start)
        let original = TimesheetDocument(settings: settings, shifts: [shift], dailyNotes: [note],
                                         transactions: [payment], timeZone: chicago)
        let schema2 = try schema2Fixture(original)
        let migrated = try JSONCodec.decode(schema2, calendar: calendar(chicago))
        XCTAssertEqual(migrated.ledgerTimeZone.source, .legacyInferred)
        XCTAssertEqual(migrated.ledgerTimeZone.identifier, chicago.identifier)
        XCTAssertEqual(migrated.settings, settings)
        XCTAssertEqual(migrated.shifts.first?.id, shift.id)
        XCTAssertEqual(migrated.shifts.first?.start, shift.start)
        XCTAssertEqual(migrated.shifts.first?.end, shift.end)
        XCTAssertEqual(migrated.shifts.first?.unpaidBreaks, shift.unpaidBreaks)
        XCTAssertEqual(migrated.shifts.first?.notes, shift.notes)
        XCTAssertEqual(migrated.dailyNotes, [note])
        XCTAssertEqual(migrated.transactions, [payment])
        XCTAssertEqual(migrated.shifts.first?.hourlyRate, ShiftRate(cents: 1800, source: .legacyEstimate))
        var restored = try JSONCodec.decode(JSONCodec.encode(migrated), calendar: calendar(tokyo))
        restored.settings.hourlyRateCents = 2200
        XCTAssertEqual(report(restored, .all, start).earnedCents, 1500)
        XCTAssertEqual(report(restored, .all, start).outstandingCents, 700)
        XCTAssertTrue(report(restored, .all, start).usesLegacyRates)
    }

    func testMalformedSchema3AndMixedVersionsAreRejected() throws {
        let start = try instant("2026-08-01T15:00:00Z")
        let document = TimesheetDocument(shifts: [
            Shift(start: start, end: start + 3600, hourlyRate: ShiftRate(cents: 1700))
        ], timeZone: chicago)
        let current = String(decoding: try JSONCodec.encode(document), as: UTF8.self)
        XCTAssertThrowsError(try LedgerTimeZone(identifier: "Mars/Olympus"))
        XCTAssertThrowsError(try LedgerTimeZone(identifier: "GMT+05:30"))
        for (old, new) in [
            (chicago.identifier.replacingOccurrences(of: "/", with: #"\/"#), "Mars"),
            (#""source" : "recorded""#, #""source" : "guessed""#),
            (#""cents" : 1700"#, #""cents" : 1700.0000000001"#),
            (#""cents" : 1700"#, #""cents" : -1"#),
            (#""cents" : 1700"#, #""cents" : 1000001"#),
            (#""schemaVersion" : 3"#, #""schemaVersion" : 2"#),
            (#""hourlyRate" :"#, #""unexpectedRate" :"#)
        ] {
            XCTAssertTrue(current.contains(old), old)
            let invalid = current.replacingOccurrences(of: old, with: new)
            XCTAssertThrowsError(try JSONCodec.decode(Data(invalid.utf8)), invalid)
        }
    }

    func testFirstLegacyOpenPinsAssumptionsAndRejectsPreUpgradeStaleWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let start = try instant("2026-08-01T15:00:00Z")
        let original = TimesheetDocument(settings: JobSettings(hourlyRateCents: 1800),
                                         shifts: [Shift(start: start, end: start + 3600)], timeZone: chicago)
        let legacy = try schema2Fixture(original)
        try legacy.write(to: DiskStore.workingFile(in: directory))
        try legacy.write(to: DiskStore.previousFile(in: directory))
        let upgraded = try DiskStore.bootstrap(in: directory, calendar: calendar(chicago))
        XCTAssertNotEqual(upgraded.bytes, legacy)
        XCTAssertEqual(try Data(contentsOf: DiskStore.previousFile(in: directory)), legacy)
        let reopened = try DiskStore.load(in: directory, calendar: calendar(tokyo))
        XCTAssertEqual(reopened.document, upgraded.document)
        XCTAssertEqual(reopened.bytes, upgraded.bytes)
        XCTAssertThrowsError(try DiskStore.save(original, in: directory, expectedBytes: legacy))
        XCTAssertEqual(try DiskStore.load(in: directory).bytes, upgraded.bytes)
        XCTAssertEqual(try DiskStore.previousVersion(in: directory, calendar: reopened.document.calendar), upgraded.document)
    }
}
