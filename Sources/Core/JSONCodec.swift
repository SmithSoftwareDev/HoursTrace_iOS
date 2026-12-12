import Foundation

public enum JSONCodec {
    // Allow room for saved rates when upgrading a previously full 64 MB file.
    private static let maximumBytes = 72_000_000

    // Bound memory even if a Files provider supplies an incorrect size or
    // the file grows during a read. A short read is not necessarily EOF.
    static func readFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(1_048_576, maximumBytes + 1 - data.count)),
              !chunk.isEmpty {
            data.append(chunk)
            try validateSize(data)
        }
        return data
    }

    public static func encode(_ document: TimesheetDocument) throws -> Data {
        try TimeMath.validate(document)
        let encoder = JSONEncoder()
        // Foundation's reference-date seconds preserve subsecond instants on round trip.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        guard data.count > maximumBytes else { return data }
        // Imported files may have been packed without indentation.
        encoder.outputFormatting = [.sortedKeys]
        let compact = try encoder.encode(document)
        try validateSize(compact)
        return compact
    }

    public static func decode(_ data: Data, calendar: Calendar = .current) throws -> TimesheetDocument {
        try decodeForStorage(data, calendar: calendar).document
    }

    static func decodeForStorage(_ data: Data, calendar: Calendar) throws -> (document: TimesheetDocument, upgraded: Bool) {
        try validateSize(data)
        let decoder = JSONDecoder()
        let format = try decoder.decode(BackupFormat.self, from: data)
        try checkFields(in: data, schema: format.schemaVersion)
        let document: TimesheetDocument
        switch format.schemaVersion {
        case TimesheetDocument.currentSchemaVersion:
            document = try decoder.decode(TimesheetDocument.self, from: data)
        case 2:
            let legacy = try decoder.decode(NativeV2.self, from: data)
            document = TimesheetDocument(settings: legacy.settings, shifts: legacy.shifts,
                                         dailyNotes: legacy.dailyNotes, transactions: legacy.transactions,
                                         ledgerTimeZone: .capture(calendar.timeZone, source: .legacyInferred))
        case 1:
            decoder.dateDecodingStrategy = .custom { decoder in
                let text = try decoder.singleValueContainer().decode(String.self)
                // Native v1 encodes whole seconds. Foundation alone normalizes bad
                // dates and accepts extra text following the UTC offset.
                let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])\z"#
                guard text.range(of: pattern, options: .regularExpression) != nil,
                      let date = try? Date.ISO8601FormatStyle().parse(text) else {
                    throw TimesheetError.invalid("Invalid timestamp in the native backup.")
                }
                _ = try LedgerDay(isoDate: String(text.prefix(10)))
                return date
            }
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
        return (document, format.schemaVersion != TimesheetDocument.currentSchemaVersion)
    }

    // JSONDecoder collapses duplicate keys and can round fractional JSON numbers
    // to Int. Inspect the original UTF-8 tokens before trusting decoded records.
    private static func checkFields(in data: Data, schema: Int?) throws {
        // Native schemas have fixed containers. JSONDecoder alone ignores a
        // misplaced collection, even if it contains the only copy of a record.
        var root: Set<String> = ["schemaVersion", "settings", "shifts"]
        var shift: Set<String> = ["id", "start", "end", "notes"]
        if schema == 1 {
            shift.formUnion(["receivedCents", "unpaidBreakMinutes"])
        } else {
            root.formUnion(["dailyNotes", "transactions"])
            shift.formUnion(["unpaidBreaks", "legacyBreakMinutes"])
            if schema == 3 {
                root.insert("ledgerTimeZone")
                shift.insert("hourlyRate")
            }
        }
        let native: [String: Set<String>] = [
            "root": root, "shifts": shift,
            "settings": ["jobName", "hourlyRateCents", "weekStartsMonday", "overtimeAfter40Hours", "payPeriodAnchor"],
            "unpaidBreaks": ["id", "start", "end"],
            "hourlyRate": ["cents", "source"],
            "ledgerTimeZone": ["identifier", "source"],
            "dailyNotes": ["day", "text"],
            "transactions": ["id", "day", "category", "description", "amountCents", "notes", "legacyShiftID"]
        ]
        let nativeOnly: Set<String> = [
            "shifts", "receivedCents", "unpaidBreakMinutes", "payPeriodAnchor", "dailyNotes", "transactions",
            "unpaidBreaks", "legacyBreakMinutes", "amountCents", "legacyShiftID", "ledgerTimeZone", "hourlyRate"
        ]
        let integerFields: Set<String> = [
            "hourlyRateCents", "cents", "amountCents", "receivedCents", "legacyBreakMinutes", "unpaidBreakMinutes",
            "breakMinutes", "schemaVersion", "formatVersion", "version", "weekStartsOn", "overtimeAfterMinutes"
        ]
        try data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            let quote = UInt8(ascii: "\"")
            let whitespace = " \t\r\n".utf8
            var objects: [Set<String>] = []
            var fieldPath = ["root"]
            var index = 0
            func skipWhitespace() {
                while index < bytes.count && whitespace.contains(bytes[index]) { index += 1 }
            }
            while index < bytes.count {
                let token = bytes[index]
                index += 1
                switch token {
                case 0: throw TimesheetError.invalid("Use a UTF-8 JSON backup.")
                case UInt8(ascii: "{"):
                    objects.append([])
                    fieldPath.append("")
                case UInt8(ascii: "}"):
                    _ = objects.popLast()
                    _ = fieldPath.popLast()
                case quote: // Quoted string. Only a following colon makes it a field name.
                    let start = index
                    var escaped = false
                    while index < bytes.count && bytes[index] != quote {
                        if bytes[index] == UInt8(ascii: "\\") {
                            escaped = true
                            index += 1
                        }
                        index += 1
                    }
                    let end = index
                    index += 1
                    skipWhitespace()
                    guard index < bytes.count, bytes[index] == UInt8(ascii: ":"), !objects.isEmpty else { continue }
                    let key = escaped
                        ? try JSONDecoder().decode(String.self, from: Data(bytes[(start - 1)...end]))
                        : String(decoding: bytes[start..<end], as: UTF8.self)
                    guard objects[objects.count - 1].insert(key).inserted else {
                        throw TimesheetError.invalid("A backup object contains a duplicate field.")
                    }
                    let container = fieldPath[objects.count - 1]
                    let allowed = schema == nil ? !nativeOnly.contains(key) : native[container]?.contains(key) == true
                    guard allowed else {
                        throw TimesheetError.invalid("The backup has unexpected or misplaced fields.")
                    }
                    fieldPath[objects.count] = key
                    if integerFields.contains(key) {
                        index += 1
                        skipWhitespace()
                        if index < bytes.count && bytes[index] == UInt8(ascii: "-") { index += 1 }
                        while index < bytes.count && (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
                        if index < bytes.count && ".Ee".utf8.contains(bytes[index]) {
                            throw TimesheetError.invalid("Use whole numbers for cents, minutes and version fields.")
                        }
                    }
                default: continue
                }
            }
        }
    }

    private static func validateSize(_ data: Data) throws {
        guard data.count <= maximumBytes else {
            throw TimesheetError.invalid("The timesheet exceeds the supported 72 MB file size.")
        }
    }

    private static func migrate(_ legacy: NativeV1, calendar: Calendar) throws -> TimesheetDocument {
        let zone = LedgerTimeZone.capture(calendar.timeZone, source: .legacyInferred)
        let migrationCalendar = zone.calendar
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
                    id: entry.id, day: LedgerDay(containing: entry.start, calendar: migrationCalendar),
                    category: .paymentReceived, description: "Imported shift advance",
                    amountCents: entry.receivedCents, legacyShiftID: entry.id
                ))
            }
        }
        return TimesheetDocument(settings: legacy.settings, shifts: shifts, transactions: transactions, ledgerTimeZone: zone)
    }

    private static func migrate(_ web: WebData, calendar input: Calendar) throws -> TimesheetDocument {
        guard web.version == 1, [0, 1].contains(web.settings.weekStartsOn),
              [0, 2400].contains(web.settings.overtimeAfterMinutes) else {
            throw TimesheetError.incompatibleBackup
        }
        let settings = JobSettings(jobName: web.settings.jobName, hourlyRateCents: web.settings.hourlyRateCents,
                                   weekStartsMonday: web.settings.weekStartsOn == 1,
                                   overtimeAfter40Hours: web.settings.overtimeAfterMinutes == 2400)
        let zone = LedgerTimeZone.capture(input.timeZone, source: .legacyInferred)
        let calendar = zone.calendar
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
        return TimesheetDocument(settings: settings, shifts: shifts, ledgerTimeZone: zone)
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

    private enum CodingKeys: String, CodingKey { case schemaVersion, app, formatVersion, version }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = values.contains(.schemaVersion) ? try values.decode(Int.self, forKey: .schemaVersion) : nil
        app = try values.decodeIfPresent(String.self, forKey: .app)
        formatVersion = try values.decodeIfPresent(Int.self, forKey: .formatVersion)
        version = try values.decodeIfPresent(Int.self, forKey: .version)
    }
}

private struct NativeV2: Decodable {
    let settings: JobSettings
    let shifts: [Shift]
    let dailyNotes: [DailyNote]
    let transactions: [FinancialTransaction]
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
