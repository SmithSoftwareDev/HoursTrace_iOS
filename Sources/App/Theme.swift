import Foundation
#if os(iOS)
import SwiftUI

// Original, muted dark palette; no external fonts or image assets.
enum Theme {
    static let background = Color(red: 0.060, green: 0.081, blue: 0.113)
    static let surface = Color(red: 0.110, green: 0.140, blue: 0.180)
    static let accent = Color(red: 0.51, green: 0.79, blue: 0.71)
    static let secondary = Color(red: 0.64, green: 0.71, blue: 0.77)
}

#endif

enum ViewFormat {
    static func duration(_ minutes: Int) -> String {
        "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }
    static func worked(_ minutes: Int, pendingBreakMinutes: Int) -> String {
        pendingBreakMinutes > 0 ? "Up to \(duration(minutes))" : duration(minutes)
    }
    static func date(_ date: Date, _ format: Date.FormatStyle, calendar: Calendar) -> String {
        var format = format
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        return date.formatted(format)
    }

    static func day(_ day: LedgerDay, calendar: Calendar) -> String {
        guard let start = day.start(in: calendar) else { return day.isoDate }
        return date(start, .dateTime.weekday(.abbreviated).month(.abbreviated).day().year(), calendar: calendar)
    }

    static func interval(_ start: Date, _ end: Date, calendar: Calendar) -> String {
        let clock = Date.FormatStyle.dateTime.hour().minute()
        let zone = calendar.timeZone
        let showOffsets = zone.secondsFromGMT(for: start) != zone.secondsFromGMT(for: end) ||
            TimeMath.alternateOccurrence(of: start, calendar: calendar) != nil ||
            TimeMath.alternateOccurrence(of: end, calendar: calendar) != nil
        let format = showOffsets ? clock.timeZone(.iso8601(.short)) : clock
        return "\(date(start, format, calendar: calendar)) – \(date(end, format, calendar: calendar))"
    }

    static func money(_ cents: Int) -> String {
        let value = Decimal(cents) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: value as NSDecimalNumber) ?? (cents < 0 ? "−" : "") + "USD " + rateText(abs(cents))
    }
    static func rateText(_ cents: Int) -> String {
        "\(cents / 100).\(String(format: "%02d", cents % 100))"
    }
    static func parseCents(_ text: String) -> Int? {
        let separator = Locale.current.decimalSeparator ?? "."
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: separator, with: ".")
        guard value.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else {
            return nil
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard let dollars = Int(parts[0]), dollars <= 1_000_000 else { return nil }
        let fractional = parts.count > 1 ? String(parts[1]) : ""
        let cents = Int(fractional.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0
        return dollars * 100 + cents
    }
}

#if os(iOS)
extension View {
    func ledgerList() -> some View {
        self
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
    }
}
#endif
