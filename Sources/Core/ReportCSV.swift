import Foundation

extension TimeMath {
    /// Complete export when used with an all-records report. Each Shift row is a
    /// report allocation; the shift ID and original bounds identify the source record.
    public static func csvReport(_ document: TimesheetDocument, report: PeriodTotals) -> Data {
        let calendar = document.calendar
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"

        func money(_ cents: Int) -> String {
            let absolute = abs(cents)
            return (cents < 0 ? "-" : "") + "\(absolute / 100).\(String(format: "%02d", absolute % 100))"
        }
        func safeText(_ value: String) -> String {
            let first = value.unicodeScalars.first {
                !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint &&
                    $0.properties.generalCategory != .control
            }
            guard let first, "=+-@＝＋－＠".unicodeScalars.contains(first) else { return value }
            return "'" + value
        }

        let job = safeText(document.settings.jobName)
        var lines = [CSVColumn.allCases.map(\.rawValue).joined(separator: ",")]
        func addRow(_ type: String, _ fields: [CSVColumn: String]) {
            var cells = Array(repeating: "", count: CSVColumn.allCases.count)
            cells[CSVColumn.type.index] = type
            cells[CSVColumn.job.index] = job
            cells[CSVColumn.timeZone.index] = document.ledgerTimeZone.identifier
            cells[CSVColumn.timeZoneSource.index] = document.ledgerTimeZone.source.rawValue
            for (column, value) in fields { cells[column.index] = value }
            let escaped = cells.map { value -> String in
                guard value.utf8.contains(where: { [10, 13, 34, 44].contains($0) }) ||
                    value.hasPrefix("'") else { return value }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
            }
            lines.append(escaped.joined(separator: ","))
        }

        var cumulative: Int64 = 0
        var allocated = 0
        var exportedBreaks = Set<UUID>()
        let portions = periodBreakPortions(report)
        for row in report.rows {
            let shift = row.shift
            let rate = shift.hourlyRate!
            cumulative += payNumerator(for: row)
            let amount = roundedPay(cumulative) - allocated
            allocated += amount
            let first = row.slices[0]
            let last = row.slices.last!
            let allocationDate = first.day == last.day ? LedgerDay(containing: first.day, calendar: calendar).isoDate : ""
            addRow("Shift", [
                .id: shift.id.uuidString, .date: allocationDate,
                .start: formatter.string(from: shift.start), .end: formatter.string(from: shift.end),
                .portionStart: formatter.string(from: first.start), .portionEnd: formatter.string(from: last.end),
                .breakMinutes: String(row.unpaidBreakMinutes), .legacyBreak: String(shift.legacyBreakMinutes),
                .pendingBreak: String(row.pendingBreakMinutes), .worked: String(row.workedMinutes),
                .regular: String(row.regularMinutes), .overtime: String(row.overtimeMinutes),
                .rate: money(rate.cents), .rateSource: rate.source.rawValue, .wages: money(amount), .balance: money(amount),
                .overtimePending: row.hasUnresolvedOvertime ? "Yes" : "", .notes: safeText(shift.notes)
            ])

            if exportedBreaks.insert(shift.id).inserted {
                for item in shift.unpaidBreaks {
                    if let portions, portions[shift.id]?.contains(where: {
                        item.end > $0.start && item.start < $0.end
                    }) != true { continue }
                    addRow("Timed break", [.id: item.id.uuidString, .shiftID: shift.id.uuidString,
                                           .start: formatter.string(from: item.start), .end: formatter.string(from: item.end)])
                }
            }
        }
        for note in report.dailyNotes {
            addRow("Daily note", [.date: note.day.isoDate, .notes: safeText(note.text)])
        }
        for transaction in report.transactions {
            let amount = money(transaction.amountCents)
            var fields: [CSVColumn: String] = [
                .id: transaction.id.uuidString, .date: transaction.day.isoDate,
                .category: transaction.category.rawValue, .description: safeText(transaction.description),
                .notes: safeText(transaction.notes ?? ""), .shiftID: transaction.legacyShiftID?.uuidString ?? ""
            ]
            switch transaction.category {
            case .paymentReceived:
                fields[.received] = amount
                fields[.balance] = money(-transaction.amountCents)
            case .additionalCompensation:
                fields[.compensation] = amount
                fields[.balance] = amount
            case .reimbursableExpense:
                fields[.reimbursable] = amount
                fields[.balance] = amount
            case .nonReimbursableExpense:
                fields[.nonReimbursable] = amount
            }
            addRow("Transaction", fields)
        }
        let rates = Set(report.rows.map { $0.shift.hourlyRate!.cents })
        let commonRate = rates.count == 1 ? rates.first.map(money) ?? "" : ""
        addRow("Total", [
            .portionStart: formatter.string(from: report.range.start), .portionEnd: formatter.string(from: report.range.end),
            .breakMinutes: String(report.rows.reduce(0) { $0 + $1.unpaidBreakMinutes }),
            .pendingBreak: String(report.pendingBreakMinutes), .worked: String(report.workedMinutes),
            .regular: String(report.regularMinutes), .overtime: String(report.overtimeMinutes), .rate: commonRate,
            .wages: money(report.earnedCents), .received: money(report.receivedCents),
            .compensation: money(report.financial.additionalCompensationCents),
            .reimbursable: money(report.financial.reimbursableExpensesCents),
            .nonReimbursable: money(report.financial.nonReimbursableExpensesCents), .balance: money(report.outstandingCents),
            .overtimePending: report.hasUnresolvedOvertime ? "Yes" : "",
            .balanceScope: report.period == .all ? "All records" : "Period only",
            .rounding: "Wages rounded once for this report"
        ])
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func periodBreakPortions(_ report: PeriodTotals) -> [UUID: [ShiftSlice]]? {
        guard report.period != .all else { return nil }
        return Dictionary(grouping: report.slices, by: \.id)
    }
}

private enum CSVColumn: String, CaseIterable, Hashable {
    case type = "Record type", job = "Job", id = "Record ID", shiftID = "Related shift ID", date = "Date"
    case start = "Record start", end = "Record end", portionStart = "Allocation start", portionEnd = "Allocation end exclusive"
    case breakMinutes = "Applied unpaid break minutes", legacyBreak = "Original untimed break minutes"
    case pendingBreak = "Potential unpaid minutes pending allocation", worked = "Worked minutes"
    case regular = "Regular minutes", overtime = "Overtime minutes", rate = "Hourly rate USD"
    case wages = "Estimated wages USD", received = "Payments received USD", compensation = "Additional compensation USD"
    case reimbursable = "Reimbursable expenses USD", nonReimbursable = "Non-reimbursable expenses USD"
    case balance = "Balance USD", overtimePending = "Overtime pending", category = "Transaction category"
    case description = "Description", notes = "Notes"
    case rateSource = "Rate source", timeZone = "Ledger time zone", timeZoneSource = "Ledger time zone source"
    case balanceScope = "Balance scope", rounding = "Rounding"

    private static let indices = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($0.element, $0.offset) })
    var index: Int { Self.indices[self]! }
}
