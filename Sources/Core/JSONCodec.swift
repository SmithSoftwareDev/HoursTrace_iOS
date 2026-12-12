import Foundation

public enum JSONCodec {
    public static func encode(_ document: TimesheetDocument) throws -> Data {
        try TimeMath.validate(document)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data, calendar: Calendar = .current) throws -> TimesheetDocument {
        guard data.count <= 20_000_000 else {
            throw TimesheetError.invalid("The backup is larger than the allowed 20 MB.")
        }
        // Explicitly distinguish current native format from the older web backup.
        let value = try JSONSerialization.jsonObject(with: data)
        guard let root = value as? [String: Any] else { throw TimesheetError.incompatibleBackup }
        if root["schemaVersion"] != nil {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let document = try decoder.decode(TimesheetDocument.self, from: data)
            try TimeMath.validate(document)
            return document
        }
        let legacy: WebBackup
        if root["app"] as? String == "SplitHours" && root["formatVersion"] as? Int == 1 {
            legacy = try JSONDecoder().decode(WebBackup.self, from: data)
        } else if root["version"] as? Int == 1 && root["entries"] != nil {
            legacy = WebBackup(app: "SplitHours", formatVersion: 1,
                               data: try JSONDecoder().decode(WebData.self, from: data))
        } else { throw TimesheetError.incompatibleBackup }

        guard legacy.data.version == 1 else { throw TimesheetError.incompatibleBackup }
        let webSettings = legacy.data.settings
        guard [0, 1].contains(webSettings.weekStartsOn),
              [0, 2400].contains(webSettings.overtimeAfterMinutes) else {
            throw TimesheetError.incompatibleBackup
        }
        let settings = JobSettings(jobName: webSettings.jobName,
                                   hourlyRateCents: webSettings.hourlyRateCents,
                                   weekStartsMonday: webSettings.weekStartsOn == 1,
                                   overtimeAfter40Hours: webSettings.overtimeAfterMinutes == 2400)
        var seen = Set<String>()
        let shifts = try legacy.data.entries.map { item -> Shift in
            guard seen.insert(item.id).inserted else {
                throw TimesheetError.invalid("Duplicate session in web backup.")
            }
            let start = try webDate(date: item.date, clock: item.start, calendar: calendar)
            var end = try webDate(date: item.date, clock: item.end, calendar: calendar)
            if end <= start && item.end < item.start {
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: end) else {
                    throw TimesheetError.invalid("Invalid overnight session.")
                }
                end = tomorrow
            }
            return Shift(start: start, end: end,
                         unpaidBreakMinutes: item.breakMinutes, notes: item.notes)
        }
        let document = TimesheetDocument(settings: settings, shifts: shifts)
        try TimeMath.validate(document)
        return document
    }

    private static func webDate(date: String, clock: String, calendar: Calendar) throws -> Date {
        let datePieces = date.split(separator: "-").compactMap { Int($0) }
        let timePieces = clock.split(separator: ":").compactMap { Int($0) }
        guard datePieces.count == 3, timePieces.count == 2,
              datePieces[0] >= 2000, datePieces[0] <= 2100,
              (0...23).contains(timePieces[0]), (0...59).contains(timePieces[1]) else {
            throw TimesheetError.invalid("Invalid date or time in web backup.")
        }
        let components = DateComponents(year: datePieces[0], month: datePieces[1],
                                        day: datePieces[2], hour: timePieces[0],
                                        minute: timePieces[1])
        guard let result = calendar.date(from: components) else {
            throw TimesheetError.invalid("Invalid local date in web backup.")
        }
        let got = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: result)
        guard got.year == components.year, got.month == components.month,
              got.day == components.day, got.hour == components.hour,
              got.minute == components.minute else {
            throw TimesheetError.invalid("A web backup time is invalid during a clock change.")
        }
        return result
    }
}

private struct WebBackup: Decodable {
    let app: String
    let formatVersion: Int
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
