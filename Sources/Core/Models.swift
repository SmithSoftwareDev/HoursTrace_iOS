import Foundation

public struct WorkBreak: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date

    public init(id: UUID = UUID(), start: Date, end: Date) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public struct Shift: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var unpaidBreaks: [WorkBreak]
    public var notes: String

    /// Migrated duration-only break. Its time within the shift is unknown.
    public private(set) var legacyBreakMinutes: Int

    public init(id: UUID = UUID(), start: Date, end: Date,
                unpaidBreaks: [WorkBreak] = [], notes: String = "") {
        self.init(id: id, start: start, end: end, unpaidBreaks: unpaidBreaks, notes: notes,
                  legacyBreakMinutes: 0)
    }

    init(id: UUID = UUID(), start: Date, end: Date, unpaidBreaks: [WorkBreak] = [],
         notes: String = "", legacyBreakMinutes: Int) {
        self.id = id
        self.start = start
        self.end = end
        self.unpaidBreaks = unpaidBreaks
        self.notes = notes
        self.legacyBreakMinutes = legacyBreakMinutes
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, unpaidBreaks, notes, legacyBreakMinutes }
    private enum V1Keys: String, CodingKey { case unpaidBreakMinutes, receivedCents }

    public init(from decoder: Decoder) throws {
        let oldFields = try decoder.container(keyedBy: V1Keys.self)
        guard !oldFields.contains(.unpaidBreakMinutes), !oldFields.contains(.receivedCents) else {
            throw TimesheetError.invalid("A current shift contains legacy break or payment fields.")
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        start = try fields.decode(Date.self, forKey: .start)
        end = try fields.decode(Date.self, forKey: .end)
        unpaidBreaks = try fields.decode([WorkBreak].self, forKey: .unpaidBreaks)
        notes = try fields.decode(String.self, forKey: .notes)
        legacyBreakMinutes = try fields.decode(Int.self, forKey: .legacyBreakMinutes)
    }
}

/// A Gregorian civil date stored independently of any instant or time zone.
public struct LedgerDay: Codable, Hashable, Comparable, Sendable {
    public let isoDate: String

    public init(containing date: Date, calendar: Calendar = .current) {
        let components = calendar.ledgerCalendar.dateComponents([.year, .month, .day], from: date)
        isoDate = String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }

    public init(isoDate: String) throws {
        guard isoDate.utf8.count == 10,
              let components = Self.components(for: isoDate),
              let date = Self.utc.date(from: components),
              LedgerDay(containing: date, calendar: Self.utc).isoDate == isoDate else {
            throw TimesheetError.invalid("A ledger date must be a valid date in YYYY-MM-DD format.")
        }
        self.isoDate = isoDate
    }

    public func start(in calendar: Calendar = .current) -> Date? {
        let calendar = calendar.ledgerCalendar
        guard let components = Self.components(for: isoDate),
              let date = calendar.date(from: components),
              LedgerDay(containing: date, calendar: calendar) == self else { return nil }
        return calendar.startOfDay(for: date)
    }

    public init(from decoder: Decoder) throws {
        try self.init(isoDate: decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isoDate)
    }

    public static func < (lhs: LedgerDay, rhs: LedgerDay) -> Bool {
        lhs.isoDate < rhs.isoDate
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func components(for date: String) -> DateComponents? {
        let pieces = date.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, let year = Int(pieces[0]), let month = Int(pieces[1]),
              let day = Int(pieces[2]), (1...9999).contains(year),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }
}

extension Calendar {
    var ledgerCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

public struct DailyNote: Codable, Identifiable, Equatable, Sendable {
    public var day: LedgerDay
    public var text: String
    public var id: LedgerDay { day }

    public init(day: LedgerDay, text: String) {
        self.day = day
        self.text = text
    }
}

public enum TransactionCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case paymentReceived
    case additionalCompensation
    case reimbursableExpense
    case nonReimbursableExpense

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .paymentReceived: return "Payment received"
        case .additionalCompensation: return "Additional compensation"
        case .reimbursableExpense: return "Reimbursable expense"
        case .nonReimbursableExpense: return "Non-reimbursable expense"
        }
    }
}

public struct FinancialTransaction: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var day: LedgerDay
    public var category: TransactionCategory
    public var description: String
    public var amountCents: Int
    public var notes: String?
    /// Provenance only. The original shift can be edited or deleted independently.
    public let legacyShiftID: UUID?

    public init(id: UUID = UUID(), day: LedgerDay, category: TransactionCategory,
                description: String, amountCents: Int, notes: String? = nil,
                legacyShiftID: UUID? = nil) {
        self.id = id
        self.day = day
        self.category = category
        self.description = description
        self.amountCents = amountCents
        self.notes = notes
        self.legacyShiftID = legacyShiftID
    }
}

public struct JobSettings: Codable, Equatable, Sendable {
    public var jobName: String
    public var hourlyRateCents: Int
    public var weekStartsMonday: Bool
    public var overtimeAfter40Hours: Bool
    public var payPeriodAnchor: Date?

    public init(jobName: String = "My Job", hourlyRateCents: Int = 0,
                weekStartsMonday: Bool = false, overtimeAfter40Hours: Bool = false,
                payPeriodAnchor: Date? = nil) {
        self.jobName = jobName
        self.hourlyRateCents = hourlyRateCents
        self.weekStartsMonday = weekStartsMonday
        self.overtimeAfter40Hours = overtimeAfter40Hours
        self.payPeriodAnchor = payPeriodAnchor
    }
}

public struct TimesheetDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public var settings: JobSettings
    public var shifts: [Shift]
    public private(set) var dailyNotes: [DailyNote]
    public private(set) var transactions: [FinancialTransaction]

    public init(settings: JobSettings = JobSettings(), shifts: [Shift] = [],
                dailyNotes: [DailyNote] = [], transactions: [FinancialTransaction] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.settings = settings
        self.shifts = shifts
        self.dailyNotes = dailyNotes
        self.transactions = transactions
    }

    public func dailyNote(for day: LedgerDay) -> DailyNote? {
        dailyNotes.first { $0.day == day }
    }

    public mutating func upsert(_ note: DailyNote) {
        if let index = dailyNotes.firstIndex(where: { $0.day == note.day }) {
            dailyNotes[index] = note
        } else {
            dailyNotes.append(note)
        }
    }

    public mutating func deleteDailyNote(for day: LedgerDay) throws {
        guard let index = dailyNotes.firstIndex(where: { $0.day == day }) else {
            throw TimesheetError.invalid("This daily note no longer exists.")
        }
        dailyNotes.remove(at: index)
    }

    public mutating func upsert(_ transaction: FinancialTransaction) {
        if let index = transactions.firstIndex(where: { $0.id == transaction.id }) {
            transactions[index] = transaction
        } else {
            transactions.append(transaction)
        }
    }

    public mutating func deleteTransaction(id: UUID) throws {
        guard let index = transactions.firstIndex(where: { $0.id == id }) else {
            throw TimesheetError.invalid("This transaction no longer exists.")
        }
        transactions.remove(at: index)
    }
}

public enum TimesheetError: Error, Equatable, LocalizedError {
    case invalid(String)
    case incompatibleBackup

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .incompatibleBackup:
            return "This is not a recognized SplitHours backup. The file was not imported."
        }
    }
}
