import SwiftUI

// Original, muted dark palette; no external fonts or image assets.
enum Theme {
    static let background = Color(red: 0.060, green: 0.081, blue: 0.113)
    static let panel = Color(red: 0.115, green: 0.146, blue: 0.187)
    static let elevated = Color(red: 0.156, green: 0.192, blue: 0.233)
    static let accent = Color(red: 0.51, green: 0.79, blue: 0.71)
    static let secondary = Color(red: 0.64, green: 0.71, blue: 0.77)
    static let foreground = Color(red: 0.91, green: 0.95, blue: 0.97)
}

enum ViewFormat {
    static func duration(_ minutes: Int) -> String {
        "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }
    static func worked(_ minutes: Int, pendingBreakMinutes: Int) -> String {
        pendingBreakMinutes > 0 ? "Up to \(duration(minutes))" : duration(minutes)
    }
    static func money(_ cents: Int) -> String {
        let value = Decimal(cents) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: value as NSDecimalNumber) ?? "$0.00"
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

struct TintedCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
    }
}
