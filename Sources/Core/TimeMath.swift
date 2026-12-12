import Foundation

public struct DayTotals: Equatable {
    public let date: Date
    public let shifts: [Shift]
    public let workedMinutes: Int
    public let receivedCents: Int
}

public struct WeekTotals: Equatable {
    public let days: [DayTotals]
    public let workedMinutes: Int
    public let regularMinutes: Int
    public let overtimeMinutes: Int
    public let earnedCents: Int
    public let receivedCents: Int
    public var outstandingCents: Int { earnedCents - receivedCents }
    public var sessionCount: Int { days.reduce(0) { $0 + $1.shifts.count } }
}

public enum TimeMath {
    private static let maximumShifts = 50_000

    public static func minutes(for shift: Shift) -> Int {
        Int((shift.end.timeIntervalSince(shift.start) / 60).rounded()) - shift.unpaidBreakMinutes
    }

    public static func validate(_ shift: Shift) throws {
        let first = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01
        let last = Date(timeIntervalSince1970: 4_133_980_800) // 2101-01-01
        guard shift.start >= first, shift.start < last, shift.end > shift.start,
              shift.end <= last else {
            throw TimesheetError.invalid("Enter a valid start and end date.")
        }
        let minutes = Int((shift.end.timeIntervalSince(shift.start) / 60).rounded())
        guard minutes > 0, minutes <= 1440 else {
            throw TimesheetError.invalid("Each session must be 1 minute to 24 hours long.")
        }
        guard shift.unpaidBreakMinutes >= 0, shift.unpaidBreakMinutes < minutes else {
            throw TimesheetError.invalid("The unpaid break must be shorter than the session.")
        }
        guard (0...100_000_000).contains(shift.receivedCents) else {
            throw TimesheetError.invalid("Received payment is outside the supported range.")
        }
        guard shift.notes.count <= 500 else {
            throw TimesheetError.invalid("Notes must be 500 characters or fewer.")
        }
    }

    public static func validate(_ document: TimesheetDocument) throws {
        guard document.schemaVersion == 1 else { throw TimesheetError.incompatibleBackup }
        let name = document.settings.jobName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            throw TimesheetError.invalid("Job name must be between 1 and 80 characters.")
        }
        guard (0...1_000_000).contains(document.settings.hourlyRateCents) else {
            throw TimesheetError.invalid("Hourly rate must be between $0 and $10,000.")
        }
        if let anchor = document.settings.payPeriodAnchor {
            guard anchor >= Date(timeIntervalSince1970: 946_684_800),
                  anchor < Date(timeIntervalSince1970: 4_133_980_800) else {
                throw TimesheetError.invalid("Choose a pay-period starting date from 2000 through 2100.")
            }
        }
        guard document.shifts.count <= maximumShifts else {
            throw TimesheetError.invalid("Too many sessions in this file.")
        }
        var ids = Set<UUID>()
        let ordered = document.shifts.sorted { $0.start < $1.start }
        for shift in ordered {
            try validate(shift)
            guard ids.insert(shift.id).inserted else {
                throw TimesheetError.invalid("The file contains duplicate session identifiers.")
            }
        }
        if ordered.count >= 2 {
            for index in 1..<ordered.count {
                guard ordered[index - 1].end <= ordered[index].start else {
                    throw TimesheetError.invalid("Sessions must not overlap.")
                }
            }
        }
    }

    public static func weekStart(containing date: Date, monday: Bool,
                                 calendar inputCalendar: Calendar = .current) -> Date {
        var calendar = inputCalendar
        calendar.firstWeekday = monday ? 2 : 1
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let difference = (weekday - calendar.firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -difference, to: day)!
    }

    public static func weekTotals(_ document: TimesheetDocument, containing date: Date,
                                  calendar: Calendar = .current) -> WeekTotals {
        let beginning = weekStart(containing: date, monday: document.settings.weekStartsMonday,
                                  calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 7, to: beginning)!
        let entries = document.shifts.filter { $0.start >= beginning && $0.start < end }
        var days: [DayTotals] = []
        for offset in 0..<7 {
            let day = calendar.date(byAdding: .day, value: offset, to: beginning)!
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day)!
            let shifts = entries.filter { $0.start >= day && $0.start < dayEnd }
                                .sorted { $0.start < $1.start }
            days.append(DayTotals(date: day, shifts: shifts,
                                  workedMinutes: shifts.reduce(0) { $0 + minutes(for: $1) },
                                  receivedCents: shifts.reduce(0) { $0 + $1.receivedCents }))
        }
        let totalMinutes = days.reduce(0) { $0 + $1.workedMinutes }
        let threshold = document.settings.overtimeAfter40Hours ? 2400 : Int.max
        let overtime = max(0, totalMinutes - threshold)
        let regular = totalMinutes - overtime
        let rate = Int64(document.settings.hourlyRateCents)
        // Exact rational cents, rounded once at the weekly level. 1.5x overtime.
        let numerator = (Int64(regular) * 2 + Int64(overtime) * 3) * rate
        let earned = Int((numerator + 60) / 120)
        let received = days.reduce(0) { $0 + $1.receivedCents }
        return WeekTotals(days: days, workedMinutes: totalMinutes,
                          regularMinutes: regular, overtimeMinutes: overtime,
                          earnedCents: earned, receivedCents: received)
    }
}

/// Calendar periods use half-open ranges; shifts belong to their starting date.
public enum ReportPeriod: String, CaseIterable, Identifiable, Sendable {
    case day = "Day", week = "Week", payPeriod = "2 weeks", month = "Month"
    public var id: String { rawValue }

    public func range(containing date: Date, settings: JobSettings,
                      calendar: Calendar = .current) -> DateInterval {
        let start: Date
        let component: Calendar.Component
        let length: Int
        switch self {
        case .day:
            start = calendar.startOfDay(for: date); component = .day; length = 1
        case .week:
            start = TimeMath.weekStart(containing: date, monday: settings.weekStartsMonday, calendar: calendar)
            component = .day; length = 7
        case .payPeriod:
            // Without a configured anchor, use a fixed, reproducible default cycle.
            let fallback = calendar.date(from: DateComponents(year: 2026, month: 1, day: 4)) ?? date
            let anchor = TimeMath.weekStart(containing: settings.payPeriodAnchor ?? fallback,
                                            monday: settings.weekStartsMonday, calendar: calendar)
            let selected = TimeMath.weekStart(containing: date, monday: settings.weekStartsMonday, calendar: calendar)
            let difference = calendar.dateComponents([.day], from: anchor, to: selected).day ?? 0
            let index = Int(floor(Double(difference) / 14.0))
            start = calendar.date(byAdding: .day, value: index * 14, to: anchor)!
            component = .day; length = 14
        case .month:
            start = calendar.dateInterval(of: .month, for: date)!.start
            component = .month; length = 1
        }
        return DateInterval(start: start, end: calendar.date(byAdding: component, value: length, to: start)!)
    }
}

public struct ReportShift: Equatable {
    public let shift: Shift
    public let regularMinutes: Int
    public let overtimeMinutes: Int
    public var workedMinutes: Int { regularMinutes + overtimeMinutes }
}

public struct PeriodTotals: Equatable {
    public let range: DateInterval
    public let rows: [ReportShift]
    public let earnedCents: Int
    public var workedMinutes: Int { rows.reduce(0) { $0 + $1.workedMinutes } }
    public var overtimeMinutes: Int { rows.reduce(0) { $0 + $1.overtimeMinutes } }
    public var regularMinutes: Int { workedMinutes - overtimeMinutes }
    public var receivedCents: Int { rows.reduce(0) { $0 + $1.shift.receivedCents } }
    public var outstandingCents: Int { earnedCents - receivedCents }
}

extension TimeMath {
    /// Allocate weekly overtime in chronological order, including work before a report's
    /// start when the report begins partway through a week. Round pay once per report.
    public static func report(_ document: TimesheetDocument, period: ReportPeriod,
                              containing date: Date, calendar: Calendar = .current) -> PeriodTotals {
        let range = period.range(containing: date, settings: document.settings, calendar: calendar)
        let contextStart = weekStart(containing: range.start, monday: document.settings.weekStartsMonday, calendar: calendar)
        let relevant = document.shifts.filter { $0.start >= contextStart && $0.start < range.end }
            .sorted { $0.start < $1.start }
        var accumulated: [Date: Int] = [:]
        var rows: [ReportShift] = []
        var numerator: Int64 = 0
        let rate = Int64(document.settings.hourlyRateCents)
        for shift in relevant {
            let week = weekStart(containing: shift.start, monday: document.settings.weekStartsMonday, calendar: calendar)
            let previous = accumulated[week, default: 0]
            let minutes = minutes(for: shift)
            let regular = document.settings.overtimeAfter40Hours ? min(minutes, max(0, 2400 - previous)) : minutes
            let overtime = minutes - regular
            accumulated[week] = previous + minutes
            if shift.start >= range.start {
                rows.append(ReportShift(shift: shift, regularMinutes: regular, overtimeMinutes: overtime))
                numerator += (Int64(regular) * 2 + Int64(overtime) * 3) * rate
            }
        }
        return PeriodTotals(range: range, rows: rows, earnedCents: Int((numerator + 60) / 120))
    }

    /// A rectangular CSV with one row per shift and a totals row. Money uses decimal USD.
    /// Per-row estimates allocate the cumulative rounding difference so they sum to the report.
    public static func csvReport(_ document: TimesheetDocument, report: PeriodTotals,
                                 calendar: Calendar = .current) -> Data {
        func csv(_ value: String, userText: Bool = false) -> String {
            let start = value.trimmingCharacters(in: .whitespacesAndNewlines).first
            let safe = userText && (start.map { "=+-@".contains($0) } ?? false) ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func dollars(_ cents: Int) -> String {
            let absolute = abs(cents)
            return (cents < 0 ? "-" : "") + "\(absolute / 100).\(String(format: "%02d", absolute % 100))"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        let rate = document.settings.hourlyRateCents
        var lines = ["Record type,Job,Start,End,Unpaid break minutes,Worked minutes,Regular minutes,Overtime minutes,Hourly rate USD,Estimated gross USD,Received USD,Balance USD,Notes"]
        var cumulative: Int64 = 0
        var allocated = 0
        var totalBreak = 0
        for row in report.rows {
            let s = row.shift
            cumulative += (Int64(row.regularMinutes) * 2 + Int64(row.overtimeMinutes) * 3) * Int64(rate)
            let newTotal = Int((cumulative + 60) / 120)
            let earned = newTotal - allocated
            allocated = newTotal
            totalBreak += s.unpaidBreakMinutes
            lines.append(["Shift", csv(document.settings.jobName, userText: true), csv(formatter.string(from: s.start)),
                          csv(formatter.string(from: s.end)), String(s.unpaidBreakMinutes), String(row.workedMinutes),
                          String(row.regularMinutes), String(row.overtimeMinutes), dollars(rate), dollars(earned),
                          dollars(s.receivedCents), dollars(earned - s.receivedCents), csv(s.notes, userText: true)].joined(separator: ","))
        }
        lines.append(["Total", csv(document.settings.jobName, userText: true), csv(formatter.string(from: report.range.start)),
                      csv(formatter.string(from: report.range.end)), String(totalBreak), String(report.workedMinutes),
                      String(report.regularMinutes), String(report.overtimeMinutes), dollars(rate), dollars(report.earnedCents),
                      dollars(report.receivedCents), dollars(report.outstandingCents), csv("End is exclusive. Gross pay estimate before taxes.")].joined(separator: ","))
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}
