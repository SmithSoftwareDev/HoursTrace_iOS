import Foundation

public enum JSONCodec {
    private static let maximumBytes = 64_000_000

    public static func encode(_ document: TimesheetDocument) throws -> Data {
        try TimeMath.validate(document)
        let encoder = JSONEncoder()
        // Foundation's reference-date seconds preserve subsecond instants on round trip.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        try validateSize(data)
        return data
    }

    public static func decode(_ data: Data, calendar: Calendar = .current) throws -> TimesheetDocument {
        try validateSize(data)
        let decoder = JSONDecoder()
        let format = try decoder.decode(BackupFormat.self, from: data)
        let document: TimesheetDocument
        switch format.schemaVersion {
        case TimesheetDocument.currentSchemaVersion:
            document = try decoder.decode(TimesheetDocument.self, from: data)
        case 1:
            decoder.dateDecodingStrategy = .iso8601
            let legacy = try decoder.decode(NativeV1.self, from: data)
            document = try migrate(legacy, calendar: calendar)
        case nil:
            let web: WebData
            if format.app == "SplitHours", format.formatVersion == 1 {
                web = try decoder.decode(WebBackup.self, from: data).data
            } else if format.version == 1 {
                web = try decoder.decode(WebData.self, from: data)
            } else {
                throw TimesheetError.incompatibleBackup
            }
            document = try migrate(web, calendar: calendar.ledgerCalendar)
        default:
            throw TimesheetError.incompatibleBackup
        }
        try TimeMath.validate(document)
        return document
    }

    private static func validateSize(_ data: Data) throws {
        guard data.count <= maximumBytes else {
            throw TimesheetError.invalid("The timesheet exceeds the supported 64 MB file size.")
        }
    }

    private static func migrate(_ legacy: NativeV1, calendar: Calendar) throws -> TimesheetDocument {
        var shifts: [Shift] = []
        var transactions: [FinancialTransaction] = []
        for entry in legacy.shifts {
            guard (0...100_000_000).contains(entry.receivedCents) else {
                throw TimesheetError.invalid("A legacy shift contains an invalid advance amount.")
            }
            shifts.append(Shift(id: entry.id, start: entry.start, end: entry.end, notes: entry.notes,
                                legacyBreakMinutes: entry.unpaidBreakMinutes))
            if entry.receivedCents > 0 {
                transactions.append(FinancialTransaction(
                    id: entry.id, day: LedgerDay(containing: entry.start, calendar: calendar),
                    category: .paymentReceived, description: "Imported shift advance",
                    amountCents: entry.receivedCents, legacyShiftID: entry.id
                ))
            }
        }
        return TimesheetDocument(settings: legacy.settings, shifts: shifts, transactions: transactions)
    }

    private static func migrate(_ web: WebData, calendar: Calendar) throws -> TimesheetDocument {
        guard web.version == 1, [0, 1].contains(web.settings.weekStartsOn),
              [0, 2400].contains(web.settings.overtimeAfterMinutes) else {
            throw TimesheetError.incompatibleBackup
        }
        let settings = JobSettings(jobName: web.settings.jobName, hourlyRateCents: web.settings.hourlyRateCents,
                                   weekStartsMonday: web.settings.weekStartsOn == 1,
                                   overtimeAfter40Hours: web.settings.overtimeAfterMinutes == 2400)
        var seen = Set<String>()
        let shifts = try web.entries.enumerated().map { index, entry in
            guard seen.insert(entry.id).inserted else {
                throw TimesheetError.invalid("Duplicate session in web backup.")
            }
            let day = try LedgerDay(isoDate: entry.date)
            guard let dayStart = day.start(in: calendar) else {
                throw TimesheetError.invalid("Invalid local date in web backup.")
            }
            let start = try webDate(on: dayStart, clock: entry.start, calendar: calendar)
            // Compare the original wall times, then construct the end on its actual date.
            let endDay = entry.end < entry.start ? calendar.dateInterval(of: .day, for: dayStart)!.end : dayStart
            let end = try webDate(on: endDay, clock: entry.end, calendar: calendar)
            // Web identifiers are arbitrary strings. File order gives a stable import ID.
            let id = UUID(uuidString: String(format: "b10c0000-0000-4000-8000-%012llx", Int64(index)))!
            return Shift(id: id, start: start, end: end, notes: entry.notes, legacyBreakMinutes: entry.breakMinutes)
        }
        return TimesheetDocument(settings: settings, shifts: shifts)
    }

    private static func webDate(on day: Date, clock: String, calendar: Calendar) throws -> Date {
        let pieces = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard clock.utf8.count == 5, pieces.count == 2,
              let hour = Int(pieces[0]), let minute = Int(pieces[1]),
              (0...23).contains(hour), (0...59).contains(minute),
              clock == String(format: "%02d:%02d", hour, minute) else {
            throw TimesheetError.invalid("Invalid time in web backup.")
        }
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = hour
        components.minute = minute
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date) == components else {
            throw TimesheetError.invalid("A web backup time is invalid during a clock change.")
        }
        return date
    }
}

private struct BackupFormat: Decodable {
    let schemaVersion: Int?
    let app: String?
    let formatVersion: Int?
    let version: Int?

    private enum CodingKeys: String, CodingKey { case schemaVersion, app, formatVersion, version, dailyNotes, transactions }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = values.contains(.schemaVersion) ? try values.decode(Int.self, forKey: .schemaVersion) : nil
        if schemaVersion == 1 && (values.contains(.dailyNotes) || values.contains(.transactions)) {
            throw TimesheetError.invalid("A legacy backup contains current ledger fields.")
        }
        app = try values.decodeIfPresent(String.self, forKey: .app)
        formatVersion = try values.decodeIfPresent(Int.self, forKey: .formatVersion)
        version = try values.decodeIfPresent(Int.self, forKey: .version)
    }
}

private struct NativeV1: Decodable {
    let settings: JobSettings
    let shifts: [LegacyShift]
}

private struct LegacyShift: Decodable {
    let id: UUID
    let start: Date
    let end: Date
    let unpaidBreakMinutes: Int
    let receivedCents: Int
    let notes: String
}

private struct WebBackup: Decodable {
    let data: WebData
}

private struct WebData: Decodable {
    let version: Int
    let settings: WebSettings
    let entries: [WebShift]
}

private struct WebSettings: Decodable {
    let jobName: String
    let hourlyRateCents: Int
    let weekStartsOn: Int
    let overtimeAfterMinutes: Int
}

private struct WebShift: Decodable {
    let id: String
    let date: String
    let start: String
    let end: String
    let breakMinutes: Int
    let notes: String
}
