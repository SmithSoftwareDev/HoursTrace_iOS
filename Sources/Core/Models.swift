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

public struct ShiftRate: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        case recorded, legacyEstimate
    }

    public let cents: Int
    public let source: Source

    public init(cents: Int, source: Source = .recorded) {
        self.cents = cents
        self.source = source
    }
}

public struct Shift: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var unpaidBreaks: [WorkBreak]
    public var notes: String

    /// A draft can omit the rate. The document supplies it when recording the shift.
    public private(set) var hourlyRate: ShiftRate?

    /// Migrated duration-only break. Its time within the shift is unknown.
    public private(set) var legacyBreakMinutes: Int

    public init(id: UUID = UUID(), start: Date, end: Date,
                unpaidBreaks: [WorkBreak] = [], notes: String = "", hourlyRate: ShiftRate? = nil) {
        self.init(id: id, start: start, end: end, unpaidBreaks: unpaidBreaks, notes: notes,
                  legacyBreakMinutes: 0, hourlyRate: hourlyRate)
    }

    init(id: UUID = UUID(), start: Date, end: Date, unpaidBreaks: [WorkBreak] = [],
         notes: String = "", legacyBreakMinutes: Int, hourlyRate: ShiftRate? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.unpaidBreaks = unpaidBreaks
        self.notes = notes
        self.legacyBreakMinutes = legacyBreakMinutes
        self.hourlyRate = hourlyRate
    }

    public mutating func setHourlyRate(_ cents: Int) throws {
        try TimeMath.validateHourlyRate(cents)
        hourlyRate = ShiftRate(cents: cents)
    }

    func withDefaultRate(_ rate: ShiftRate) -> Shift {
        var shift = self
        shift.hourlyRate = hourlyRate ?? rate
        return shift
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, unpaidBreaks, notes, legacyBreakMinutes, hourlyRate }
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
        hourlyRate = try fields.decodeIfPresent(ShiftRate.self, forKey: .hourlyRate)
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

public struct LedgerTimeZone: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        case deviceAtCreation, legacyInferred
    }

    public let identifier: String
    public let source: Source

    public init(identifier: String, source: Source = .deviceAtCreation) throws {
        guard Self.resolve(identifier) != nil else {
            throw TimesheetError.invalid("The ledger time zone must be a supported IANA time zone.")
        }
        self.identifier = identifier
        self.source = source
    }

    static func capture(_ timeZone: TimeZone, source: Source) -> LedgerTimeZone {
        if let zone = try? LedgerTimeZone(identifier: timeZone.identifier, source: source) {
            return zone
        }
        // A whole-hour fixed device offset has an IANA Etc/GMT equivalent.
        let seconds = timeZone.secondsFromGMT()
        if seconds != 0 && seconds.isMultiple(of: 3600),
           let zone = try? LedgerTimeZone(identifier: String(format: "Etc/GMT%+d", -seconds / 3600), source: source) {
            return zone
        }
        return try! LedgerTimeZone(identifier: "Etc/UTC", source: source)
    }

    public var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.resolve(identifier)!
        return calendar
    }

    private static func resolve(_ identifier: String) -> TimeZone? {
        guard !identifier.hasPrefix("GMT+"), !identifier.hasPrefix("GMT-"),
              !identifier.hasPrefix("UTC+"), !identifier.hasPrefix("UTC-") else { return nil }
        return TimeZone(identifier: identifier)
    }

    private enum CodingKeys: String, CodingKey { case identifier, source }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(identifier: fields.decode(String.self, forKey: .identifier),
                      source: fields.decode(Source.self, forKey: .source))
    }
}

public struct TimesheetDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 3

    public let schemaVersion: Int
    public let ledgerTimeZone: LedgerTimeZone
    public var settings: JobSettings
    public private(set) var shifts: [Shift]
    public private(set) var dailyNotes: [DailyNote]
    public private(set) var transactions: [FinancialTransaction]

    public init(settings: JobSettings = JobSettings(), shifts: [Shift] = [],
                dailyNotes: [DailyNote] = [], transactions: [FinancialTransaction] = [],
                timeZone: TimeZone = .current) {
        self.init(settings: settings, shifts: shifts, dailyNotes: dailyNotes, transactions: transactions,
                  ledgerTimeZone: .capture(timeZone, source: .deviceAtCreation))
    }

    init(settings: JobSettings, shifts: [Shift], dailyNotes: [DailyNote] = [],
         transactions: [FinancialTransaction] = [], ledgerTimeZone: LedgerTimeZone) {
        self.schemaVersion = Self.currentSchemaVersion
        self.ledgerTimeZone = ledgerTimeZone
        self.settings = settings
        let source: ShiftRate.Source = ledgerTimeZone.source == .legacyInferred ? .legacyEstimate : .recorded
        let rate = ShiftRate(cents: settings.hourlyRateCents, source: source)
        self.shifts = shifts.map { $0.withDefaultRate(rate) }
        self.dailyNotes = dailyNotes
        self.transactions = transactions
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, ledgerTimeZone, settings, shifts, dailyNotes, transactions }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try fields.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == Self.currentSchemaVersion else { throw TimesheetError.incompatibleBackup }
        ledgerTimeZone = try fields.decode(LedgerTimeZone.self, forKey: .ledgerTimeZone)
        settings = try fields.decode(JobSettings.self, forKey: .settings)
        shifts = try fields.decode([Shift].self, forKey: .shifts)
        guard shifts.allSatisfy({ $0.hourlyRate != nil }) else {
            throw TimesheetError.invalid("A shift is missing its hourly rate.")
        }
        dailyNotes = try fields.decode([DailyNote].self, forKey: .dailyNotes)
        transactions = try fields.decode([FinancialTransaction].self, forKey: .transactions)
    }

    public var calendar: Calendar { ledgerTimeZone.calendar }

    public mutating func upsert(_ shift: Shift) {
        if let index = shifts.firstIndex(where: { $0.id == shift.id }) {
            shifts[index] = shift.withDefaultRate(shifts[index].hourlyRate!)
        } else {
            shifts.append(shift.withDefaultRate(ShiftRate(cents: settings.hourlyRateCents)))
        }
    }

    public mutating func deleteShift(id: UUID) throws {
        guard let index = shifts.firstIndex(where: { $0.id == id }) else {
            throw TimesheetError.invalid("This shift no longer exists.")
        }
        shifts.remove(at: index)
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
