import Foundation

public struct Shift: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var unpaidBreakMinutes: Int
    public var receivedCents: Int
    public var notes: String

    public init(id: UUID = UUID(), start: Date, end: Date,
                unpaidBreakMinutes: Int = 0, receivedCents: Int = 0, notes: String = "") {
        self.id = id
        self.start = start
        self.end = end
        self.unpaidBreakMinutes = unpaidBreakMinutes
        self.receivedCents = receivedCents
        self.notes = notes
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
    public var schemaVersion: Int
    public var settings: JobSettings
    public var shifts: [Shift]

    public init(schemaVersion: Int = 1, settings: JobSettings = JobSettings(), shifts: [Shift] = []) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.shifts = shifts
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
