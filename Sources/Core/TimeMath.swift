import Foundation

public struct ShiftSlice: Equatable, Identifiable {
    public var id: UUID { shift.id } // Source identity. Use start for individual segments.
    public let shift: Shift
    public let day: Date
    public let start: Date
    public let end: Date
    public let workedMinutes: Int
    public let unpaidBreakMinutes: Int
    public let pendingBreakMinutes: Int
}

public struct HoursDay: Identifiable, Equatable {
    public let day: LedgerDay
    public let slices: [ShiftSlice]
    public let note: DailyNote?
    public var id: LedgerDay { day }
    public var workedMinutes: Int { slices.reduce(0) { $0 + $1.workedMinutes } }
    public var pendingBreakMinutes: Int { slices.reduce(0) { $0 + $1.pendingBreakMinutes } }
}

public struct DayTotals: Equatable {
    public let date: Date
    public let slices: [ShiftSlice]
    public let receivedCents: Int
    public var shifts: [Shift] { slices.map(\.shift) }
    public var workedMinutes: Int { slices.reduce(0) { $0 + $1.workedMinutes } }
    public var pendingBreakMinutes: Int { slices.reduce(0) { $0 + $1.pendingBreakMinutes } }
}

public struct WeekTotals: Equatable {
    public let days: [DayTotals]
    public let report: PeriodTotals
    public var workedMinutes: Int { report.workedMinutes }
    public var regularMinutes: Int { report.regularMinutes }
    public var overtimeMinutes: Int { report.overtimeMinutes }
    public var earnedCents: Int { report.earnedCents }
    public var receivedCents: Int { report.receivedCents }
    public var outstandingCents: Int { report.outstandingCents }
    public var sessionCount: Int { report.shiftCount }
}

public enum TimeMath {
    private static let maximumRecords = 50_000
    private static let maximumBreaksPerShift = 120
    private static let firstSupportedInstant = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01 UTC
    private static let lastSupportedInstant = Date(timeIntervalSince1970: 4_133_980_800) // 2101-01-01 UTC
    static let firstLedgerDate = "1999-12-31"
    static let lastLedgerDate = "2101-01-01"

    private static func roundedMinutes(_ seconds: TimeInterval) -> Int {
        Int((seconds / 60).rounded())
    }

    public static func minutes(for shift: Shift) -> Int {
        let breakSeconds = shift.unpaidBreaks.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        return roundedMinutes(shift.end.timeIntervalSince(shift.start) - breakSeconds) - shift.legacyBreakMinutes
    }

    public static func validate(_ shift: Shift) throws {
        guard shift.start >= firstSupportedInstant, shift.start < lastSupportedInstant,
              shift.end > shift.start, shift.end <= lastSupportedInstant else {
            throw TimesheetError.invalid("Enter a valid start and end date.")
        }
        let elapsedMinutes = roundedMinutes(shift.end.timeIntervalSince(shift.start))
        guard (1...1440).contains(elapsedMinutes) else {
            throw TimesheetError.invalid("Each shift must be 1 minute to 24 hours long.")
        }
        guard shift.legacyBreakMinutes >= 0, shift.legacyBreakMinutes < elapsedMinutes,
              shift.legacyBreakMinutes == 0 || shift.unpaidBreaks.isEmpty else {
            throw TimesheetError.invalid("The legacy unpaid break must be shorter than the shift or replaced by timed breaks.")
        }
        guard shift.unpaidBreaks.count <= maximumBreaksPerShift else {
            throw TimesheetError.invalid("A shift can contain at most 120 unpaid breaks.")
        }
        var previousEnd = shift.start
        var breakIDs = Set<UUID>()
        for item in shift.unpaidBreaks.sorted(by: { $0.start < $1.start }) {
            guard item.start >= previousEnd, item.end > item.start, item.end <= shift.end else {
                throw TimesheetError.invalid("Unpaid breaks must be within the shift and must not overlap.")
            }
            guard breakIDs.insert(item.id).inserted else {
                throw TimesheetError.invalid("The shift contains duplicate break identifiers.")
            }
            previousEnd = item.end
        }
        guard minutes(for: shift) > 0 else {
            throw TimesheetError.invalid("The unpaid breaks must leave at least one worked minute.")
        }
        if let rate = shift.hourlyRate { try validateHourlyRate(rate.cents) }
        guard shift.notes.count <= 500 else {
            throw TimesheetError.invalid("Shift notes must be 500 characters or fewer.")
        }
    }

    static func validateHourlyRate(_ cents: Int) throws {
        guard (0...1_000_000).contains(cents) else {
            throw TimesheetError.invalid("Hourly rate must be between $0 and $10,000.")
        }
    }

    public static func validate(_ document: TimesheetDocument) throws {
        guard document.schemaVersion == TimesheetDocument.currentSchemaVersion else {
            throw TimesheetError.incompatibleBackup
        }
        let settings = document.settings
        let name = settings.jobName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            throw TimesheetError.invalid("Job name must be between 1 and 80 characters.")
        }
        try validateHourlyRate(settings.hourlyRateCents)
        if let anchor = settings.payPeriodAnchor {
            guard anchor >= firstSupportedInstant, anchor < lastSupportedInstant else {
                throw TimesheetError.invalid("Choose a pay-period starting date from 2000 through 2100.")
            }
        }
        guard document.shifts.count <= maximumRecords,
              document.dailyNotes.count <= maximumRecords,
              document.transactions.count <= maximumRecords else {
            throw TimesheetError.invalid("The file exceeds the supported record limit.")
        }

        var shiftIDs = Set<UUID>()
        var previousEnd = firstSupportedInstant
        for shift in document.shifts.sorted(by: { $0.start < $1.start }) {
            try validate(shift)
            guard shiftIDs.insert(shift.id).inserted else {
                throw TimesheetError.invalid("The file contains duplicate shift identifiers.")
            }
            guard shift.start >= previousEnd else {
                throw TimesheetError.invalid("Shifts must not overlap.")
            }
            previousEnd = shift.end
        }

        var noteDays = Set<LedgerDay>()
        for note in document.dailyNotes {
            try validate(note.day)
            guard noteDays.insert(note.day).inserted else {
                throw TimesheetError.invalid("Only one daily note is allowed per date.")
            }
            guard !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  note.text.count <= 2_000 else {
                throw TimesheetError.invalid("Daily notes must contain between 1 and 2,000 characters.")
            }
        }

        var transactionIDs = Set<UUID>()
        var migratedAdvances = Set<UUID>()
        for transaction in document.transactions {
            try validate(transaction.day)
            guard transactionIDs.insert(transaction.id).inserted else {
                throw TimesheetError.invalid("The file contains duplicate transaction identifiers.")
            }
            if let source = transaction.legacyShiftID, !migratedAdvances.insert(source).inserted {
                throw TimesheetError.invalid("The same shift advance appears more than once.")
            }
            guard (1...100_000_000).contains(transaction.amountCents) else {
                throw TimesheetError.invalid("Transaction amount must be between $0.01 and $1,000,000.")
            }
            guard !transaction.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  transaction.description.count <= 120 else {
                throw TimesheetError.invalid("Transaction descriptions must contain between 1 and 120 characters.")
            }
            guard (transaction.notes?.count ?? 0) <= 2_000 else {
                throw TimesheetError.invalid("Transaction notes must be 2,000 characters or fewer.")
            }
        }
    }

    private static func validate(_ day: LedgerDay) throws {
        guard (firstLedgerDate...lastLedgerDate).contains(day.isoDate) else {
            throw TimesheetError.invalid("This ledger date is outside the supported range.")
        }
    }

    /// Returns the other instant for the same local clock time during a fall-back.
    public static func alternateOccurrence(of date: Date, calendar: Calendar = .current) -> Date? {
        let calendar = calendar.ledgerCalendar
        // Foundation's repeatedTimePolicy can miss non-hour rollbacks. Try the
        // offsets on either side and verify the full local date and clock.
        let zone = calendar.timeZone
        let offset = zone.secondsFromGMT(for: date)
        let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        for distance: TimeInterval in [-86400, 86400] {
            let otherOffset = zone.secondsFromGMT(for: date.addingTimeInterval(distance))
            guard offset != otherOffset else { continue }
            let other = date.addingTimeInterval(TimeInterval(offset - otherOffset))
            if calendar.dateComponents(units, from: date) == calendar.dateComponents(units, from: other) {
                return other
            }
        }
        return nil
    }

    /// Use the chosen end clock time on the following day. A clock time in
    /// a daylight-saving gap requires an explicit correction in the editor.
    static func overnightEnd(start: Date, end: Date, calendar: Calendar) -> Date? {
        let clock = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: end)
        guard let hour = clock.hour, let minute = clock.minute, let second = clock.second,
              let nextDay = calendar.dateInterval(of: .day, for: start)?.end,
              let nextEnd = calendar.date(bySettingHour: hour, minute: minute, second: second, of: nextDay,
                                          matchingPolicy: .strict, repeatedTimePolicy: .first),
              calendar.isDate(nextEnd, inSameDayAs: nextDay) else { return nil }
        let candidate = nextEnd.addingTimeInterval(Double(clock.nanosecond ?? 0) / 1_000_000_000)
        if candidate > start { return candidate }
        // The first midnight may have passed before the clock returned to yesterday.
        guard let second = alternateOccurrence(of: candidate, calendar: calendar), second > start else { return nil }
        return second
    }

    // Move by nominal Gregorian dates, including dates skipped by a time-zone change.
    static func dayBoundary(_ days: Int, from date: Date, calendar: Calendar) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.day = components.day! + days
        return calendar.startOfDay(for: calendar.date(from: components)!)
    }

    public static func weekStart(containing date: Date, monday: Bool,
                                 calendar: Calendar = .current) -> Date {
        let calendar = calendar.ledgerCalendar
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let difference = (weekday - (monday ? 2 : 1) + 7) % 7
        return dayBoundary(-difference, from: day, calendar: calendar)
    }

    public static func weekTotals(_ document: TimesheetDocument, containing date: Date) -> WeekTotals {
        let calendar = document.calendar
        let report = report(document, period: .week, containing: date)
        let grouped = Dictionary(grouping: report.slices, by: \.day)
        let payments = Dictionary(grouping: report.transactions.filter { $0.category == .paymentReceived },
                                  by: \.day)
        var days: [DayTotals] = []
        var day = report.range.start
        while day < report.range.end {
            let dayPayments = payments[LedgerDay(containing: day, calendar: calendar)] ?? []
            days.append(DayTotals(date: day, slices: grouped[day] ?? [],
                                  receivedCents: dayPayments.reduce(0) { $0 + $1.amountCents }))
            day = calendar.dateInterval(of: .day, for: day)!.end
        }
        return WeekTotals(days: days, report: report)
    }

    /// Includes dates with only a note. An overnight shift contributes a slice
    /// to each day while every slice still points to the same saved shift.
    public static func hoursHistory(_ document: TimesheetDocument) -> [HoursDay] {
        let calendar = document.calendar
        var byDay: [LedgerDay: [ShiftSlice]] = [:]
        for shift in document.shifts.sorted(by: { $0.start < $1.start }) {
            for slice in slices(for: shift, calendar: calendar) {
                let day = LedgerDay(containing: slice.day, calendar: calendar)
                byDay[day, default: []].append(slice)
            }
        }
        let notes = Dictionary(document.dailyNotes.map { ($0.day, $0) },
                               uniquingKeysWith: { first, _ in first })
        let days = Set(byDay.keys).union(notes.keys).sorted(by: >)
        return days.map { HoursDay(day: $0, slices: byDay[$0] ?? [], note: notes[$0]) }
    }

    // A rollback just after midnight can return to yesterday. Foundation's
    // interval for that date can end *before* the instant being allocated.
    private static func sliceEnd(from start: Date, through limit: Date, calendar: Calendar) -> Date {
        let zone = calendar.timeZone
        let offset = zone.secondsFromGMT(for: start)
        let midnight = calendar.dateInterval(of: .day, for: start)!.end
        if midnight <= start {
            // In the repeated tail of yesterday, advance to the second midnight.
            let local = start.timeIntervalSinceReferenceDate + Double(offset)
            let next = ((local / 86400).rounded(.down) + 1) * 86400 - Double(offset)
            return min(limit, Date(timeIntervalSinceReferenceDate: next))
        }
        let end = min(limit, midnight)
        if zone.secondsFromGMT(for: end) < offset,
           let change = zone.nextDaylightSavingTimeTransition(after: start),
           change > start, change < end, calendar.startOfDay(for: start) != calendar.startOfDay(for: change) {
            return change
        }
        return end
    }

    private static func slices(for shift: Shift, calendar: Calendar) -> [ShiftSlice] {
        var pendingBreak = 0
        var result: [ShiftSlice] = []
        var start = shift.start
        var workedSeconds: TimeInterval = 0
        var breakSeconds: TimeInterval = 0
        while start < shift.end {
            let day = calendar.startOfDay(for: start)
            let end = sliceEnd(from: start, through: shift.end, calendar: calendar)
            if end < shift.end { pendingBreak = shift.legacyBreakMinutes }
            let elapsed = end.timeIntervalSince(start)
            let unpaid = shift.unpaidBreaks.reduce(TimeInterval(0)) { seconds, item in
                seconds + max(0, min(end, item.end).timeIntervalSince(max(start, item.start)))
            }
            // Differences of cumulative rounded minutes reconcile to the whole shift.
            let newWorkedSeconds = workedSeconds + elapsed - unpaid
            let newBreakSeconds = breakSeconds + unpaid
            let legacyDeduction = pendingBreak == 0 ? shift.legacyBreakMinutes : 0
            let worked = roundedMinutes(newWorkedSeconds) - roundedMinutes(workedSeconds) - legacyDeduction
            let breakMinutes = roundedMinutes(newBreakSeconds) - roundedMinutes(breakSeconds) + legacyDeduction
            result.append(ShiftSlice(shift: shift, day: day, start: start, end: end, workedMinutes: worked,
                                    unpaidBreakMinutes: breakMinutes, pendingBreakMinutes: min(pendingBreak, worked)))
            workedSeconds = newWorkedSeconds
            breakSeconds = newBreakSeconds
            start = end
        }
        return result
    }
}

/// All ranges are half-open and use local Gregorian calendar boundaries.
public enum ReportPeriod: String, CaseIterable, Identifiable, Sendable {
    case day = "Day", week = "Week", payPeriod = "2 weeks", month = "Month", all = "All"
    public var id: String { rawValue }

    public func range(containing date: Date, settings: JobSettings,
                      calendar: Calendar = .current) -> DateInterval {
        let calendar = calendar.ledgerCalendar
        switch self {
        case .day:
            return calendar.dateInterval(of: .day, for: date)!
        case .month:
            return calendar.dateInterval(of: .month, for: date)!
        case .week, .payPeriod:
            let selected = TimeMath.weekStart(containing: date, monday: settings.weekStartsMonday, calendar: calendar)
            let days = self == .week ? 7 : 14
            var start = selected
            if self == .payPeriod {
                let fallback = calendar.date(from: DateComponents(year: 2026, month: 1, day: 4))!
                let anchor = TimeMath.weekStart(containing: settings.payPeriodAnchor ?? fallback,
                                                monday: settings.weekStartsMonday, calendar: calendar)
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(secondsFromGMT: 0)!
                let anchorDate = LedgerDay(containing: anchor, calendar: calendar).start(in: utc)!
                let selectedDate = LedgerDay(containing: selected, calendar: calendar).start(in: utc)!
                let difference = utc.dateComponents([.day], from: anchorDate, to: selectedDate).day!
                let offset = ((difference % days) + days) % days
                start = TimeMath.dayBoundary(-offset, from: selected, calendar: calendar)
            }
            let end = TimeMath.dayBoundary(days, from: start, calendar: calendar)
            return DateInterval(start: start, end: end)
        case .all:
            let start = calendar.date(from: DateComponents(year: 1999, month: 12, day: 30))!
            let end = calendar.date(from: DateComponents(year: 2101, month: 1, day: 3))!
            return DateInterval(start: calendar.startOfDay(for: start), end: calendar.startOfDay(for: end))
        }
    }
}

public struct ReportShift: Equatable {
    public let slices: [ShiftSlice]
    public let regularMinutes: Int
    public let overtimeMinutes: Int
    public let unpaidBreakMinutes: Int
    public let pendingBreakMinutes: Int
    public let hasUnresolvedOvertime: Bool
    public var shift: Shift { slices[0].shift }
    public var workedMinutes: Int { regularMinutes + overtimeMinutes }
}

public struct FinancialTotals: Equatable {
    public let wagesEarnedCents: Int
    public private(set) var additionalCompensationCents = 0
    public private(set) var reimbursableExpensesCents = 0
    public private(set) var nonReimbursableExpensesCents = 0
    public private(set) var paymentsReceivedCents = 0

    public var outstandingCents: Int {
        wagesEarnedCents + additionalCompensationCents + reimbursableExpensesCents - paymentsReceivedCents
    }

    init(wagesEarnedCents: Int, transactions: [FinancialTransaction]) {
        self.wagesEarnedCents = wagesEarnedCents
        for transaction in transactions {
            switch transaction.category {
            case .paymentReceived: paymentsReceivedCents += transaction.amountCents
            case .additionalCompensation: additionalCompensationCents += transaction.amountCents
            case .reimbursableExpense: reimbursableExpensesCents += transaction.amountCents
            case .nonReimbursableExpense: nonReimbursableExpensesCents += transaction.amountCents
            }
        }
    }
}

public struct PeriodTotals: Equatable {
    public let period: ReportPeriod
    public let range: DateInterval
    public let rows: [ReportShift]
    public let dailyNotes: [DailyNote]
    public let transactions: [FinancialTransaction]
    public let financial: FinancialTotals
    public var slices: [ShiftSlice] { rows.flatMap(\.slices) }
    public var shiftCount: Int { Set(rows.map { $0.shift.id }).count }
    public var workedMinutes: Int { rows.reduce(0) { $0 + $1.workedMinutes } }
    public var overtimeMinutes: Int { rows.reduce(0) { $0 + $1.overtimeMinutes } }
    public var regularMinutes: Int { workedMinutes - overtimeMinutes }
    public var pendingBreakMinutes: Int { rows.reduce(0) { $0 + $1.pendingBreakMinutes } }
    public var hasUnresolvedOvertime: Bool { rows.contains(where: \.hasUnresolvedOvertime) }
    public var usesLegacyRates: Bool { rows.contains { $0.shift.hourlyRate?.source == .legacyEstimate } }
    public var earnedCents: Int { financial.wagesEarnedCents }
    public var receivedCents: Int { financial.paymentsReceivedCents }
    public var outstandingCents: Int { financial.outstandingCents }
}

extension TimeMath {
    private static let overtimeThreshold = 2_400

    static func payNumerator(for row: ReportShift) -> Int64 {
        (Int64(row.regularMinutes) * 2 + Int64(row.overtimeMinutes) * 3) * Int64(row.shift.hourlyRate!.cents)
    }

    static func roundedPay(_ numerator: Int64) -> Int {
        Int((numerator + 60) / 120)
    }

    public static func report(_ document: TimesheetDocument, period: ReportPeriod,
                              containing date: Date) -> PeriodTotals {
        let calendar = document.calendar
        let settings = document.settings
        let range = period.range(containing: date, settings: settings, calendar: calendar)
        func week(for date: Date) -> Date {
            weekStart(containing: date, monday: settings.weekStartsMonday, calendar: calendar)
        }
        let contextStart = settings.overtimeAfter40Hours ? week(for: range.start) : range.start
        // A repeated midnight can put part of the final date beyond range.end.
        let scanEnd = max(range.end, alternateOccurrence(of: range.end, calendar: calendar) ?? range.end)
        let shifts = document.shifts.filter { $0.end > contextStart && $0.start < scanEnd }
            .sorted { $0.start < $1.start }
        // A legacy break spanning weeks gives each week a range of possible
        // prior minutes. Once even the lower bound reaches 40h, later overtime
        // is certain again. Only the difference between the bounds is pending.
        var weekMinutes: [Date: ClosedRange<Int>] = [:]
        func allocate(_ worked: Int, in week: Date, pending: Int = 0) -> (overtime: Int, unresolved: Bool) {
            guard settings.overtimeAfter40Hours else { return (0, false) }
            let previous = weekMinutes[week] ?? 0...0
            let minimum = previous.lowerBound + worked - pending
            let maximum = previous.upperBound + worked
            weekMinutes[week] = minimum...maximum
            let possible = max(0, min(worked, maximum - overtimeThreshold))
            // A slice with no known break placement retains its base-rate estimate.
            let confirmed = pending > 0 ? 0 : max(0, min(worked, minimum - overtimeThreshold))
            return (confirmed, confirmed != possible)
        }
        func includes(_ slice: ShiftSlice) -> Bool {
            slice.day >= range.start && slice.day < range.end
        }

        var rows: [ReportShift] = []
        for shift in shifts {
            let slices = slices(for: shift, calendar: calendar)
            if shift.legacyBreakMinutes == 0 || slices.count == 1 {
                for slice in slices {
                    let pay = allocate(slice.workedMinutes, in: week(for: slice.day))
                    if includes(slice) {
                        rows.append(ReportShift(slices: [slice], regularMinutes: slice.workedMinutes - pay.overtime,
                                                overtimeMinutes: pay.overtime, unpaidBreakMinutes: slice.unpaidBreakMinutes,
                                                pendingBreakMinutes: 0, hasUnresolvedOvertime: pay.unresolved))
                    }
                }
                continue
            }

            // Duration-only legacy breaks cannot be assigned to a day. The whole shift can
            // still be reconciled, and a shift within one workweek has an exact weekly net.
            let breakMinutes = shift.legacyBreakMinutes
            let selected = slices.filter(includes)
            let includesWholeShift = selected.count == slices.count
            let firstWeek = week(for: slices[0].day)
            var overtime = 0
            var unresolved = false
            if slices.allSatisfy({ week(for: $0.day) == firstWeek }) {
                let gross = slices.reduce(0) { $0 + $1.workedMinutes }
                let couldReachOvertime = (weekMinutes[firstWeek]?.upperBound ?? 0) + gross > overtimeThreshold
                let pay = allocate(gross - breakMinutes, in: firstWeek)
                overtime = includesWholeShift ? pay.overtime : 0
                unresolved = pay.unresolved || (settings.overtimeAfter40Hours && !includesWholeShift && couldReachOvertime)
            } else {
                for slice in slices {
                    let workweek = week(for: slice.day)
                    let pay = allocate(slice.workedMinutes, in: workweek, pending: slice.pendingBreakMinutes)
                    if includes(slice) { unresolved = unresolved || pay.unresolved }
                }
            }
            if !selected.isEmpty {
                let gross = selected.reduce(0) { $0 + $1.workedMinutes }
                let appliedBreak = includesWholeShift ? breakMinutes : 0
                rows.append(ReportShift(slices: selected, regularMinutes: gross - appliedBreak - overtime,
                                        overtimeMinutes: overtime, unpaidBreakMinutes: appliedBreak,
                                        pendingBreakMinutes: includesWholeShift ? 0 : min(breakMinutes, gross),
                                        hasUnresolvedOvertime: unresolved))
            }
        }

        let startDay = LedgerDay(containing: range.start, calendar: calendar)
        let endDay = LedgerDay(containing: range.end, calendar: calendar)
        func includesDay(_ day: LedgerDay) -> Bool {
            period == .day ? day == startDay : (day >= startDay && day < endDay)
        }
        let notes = document.dailyNotes.filter { includesDay($0.day) }.sorted { $0.day < $1.day }
        let transactions = document.transactions.filter { includesDay($0.day) }.sorted {
            $0.day == $1.day ? $0.id.uuidString < $1.id.uuidString : $0.day < $1.day
        }
        let numerator = rows.reduce(Int64(0)) { $0 + payNumerator(for: $1) }
        let financial = FinancialTotals(wagesEarnedCents: roundedPay(numerator), transactions: transactions)
        return PeriodTotals(period: period, range: range, rows: rows, dailyNotes: notes, transactions: transactions, financial: financial)
    }
}
