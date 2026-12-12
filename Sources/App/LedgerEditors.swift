import SwiftUI

struct DailyNoteEditor: View {
    @ObservedObject var store: TimesheetStore
    let day: LedgerDay
    @Environment(\.dismiss) private var dismiss
    @State private var original: DailyNote?
    @State private var text: String
    @State private var error: String?
    @State private var confirmDeletion = false

    init(store: TimesheetStore, day: LedgerDay) {
        self.store = store
        self.day = day
        let note = store.document.dailyNote(for: day)
        _original = State(initialValue: note)
        _text = State(initialValue: note?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(day.isoDate) {
                    TextField("Workday notes", text: $text, axis: .vertical).lineLimit(4...10)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if original != nil {
                    Button("Delete note", role: .destructive) { confirmDeletion = true }
                }
            }
            .ledgerList()
            .navigationTitle("Daily note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!store.isReady)
                }
            }
            .confirmationDialog("Delete this daily note?", isPresented: $confirmDeletion) {
                Button("Delete note", role: .destructive) { delete() }
            }
        }
        .tint(Theme.accent)
    }

    private func save() {
        do {
            try store.upsert(DailyNote(day: day, text: text), replacing: original)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func delete() {
        guard let original else { return }
        do {
            try store.delete(original)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct FinancialLedgerView: View {
    let document: TimesheetDocument
    let onEdit: (FinancialTransaction) -> Void

    var body: some View {
        let byDay = Dictionary(grouping: document.transactions, by: \.day)
        List {
            if byDay.isEmpty {
                ContentUnavailableView("No transactions", systemImage: "dollarsign.circle",
                                       description: Text("Add a payment, additional compensation, or an expense."))
            }
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                Section(ViewFormat.day(day, calendar: document.calendar)) {
                    ForEach((byDay[day] ?? []).reversed()) { transaction in
                        Button { onEdit(transaction) } label: {
                            LabeledContent {
                                Text(ViewFormat.money(transaction.amountCents)).monospacedDigit()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(transaction.description).foregroundStyle(.primary)
                                    Text(transaction.category.label)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .accessibilityHint("Opens the transaction editor")
                    }
                }
            }
        }
        .ledgerList()
        .navigationTitle("Payments & Expenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TransactionEditor: View {
    @ObservedObject var store: TimesheetStore
    let transaction: FinancialTransaction?
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var category: TransactionCategory
    @State private var description: String
    @State private var amount: String
    @State private var notes: String
    @State private var error: String?
    @State private var confirmDeletion = false

    private static let civilCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(store: TimesheetStore, transaction: FinancialTransaction?, defaultDay: LedgerDay) {
        self.store = store
        self.transaction = transaction
        _date = State(initialValue: (transaction?.day ?? defaultDay).start(in: Self.civilCalendar) ?? Date())
        _category = State(initialValue: transaction?.category ?? .paymentReceived)
        _description = State(initialValue: transaction?.description ?? "")
        _amount = State(initialValue: transaction.map { ViewFormat.rateText($0.amountCents) } ?? "")
        _notes = State(initialValue: transaction?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .environment(\.calendar, Self.civilCalendar)
                    .environment(\.timeZone, Self.civilCalendar.timeZone)
                Picker("Category", selection: $category) {
                    ForEach(TransactionCategory.allCases) { type in Text(type.label).tag(type) }
                }
                TextField("Description", text: $description)
                TextField("Amount (USD)", text: $amount).keyboardType(.decimalPad)
                Text(balanceEffect).font(.footnote).foregroundStyle(.secondary)
                TextField("Notes (optional)", text: $notes, axis: .vertical).lineLimit(2...6)
                if transaction?.legacyShiftID != nil {
                    Text("Imported shift advance. The original payment date was unrecorded. Review the date.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if transaction != nil {
                    Button("Delete transaction", role: .destructive) { confirmDeletion = true }
                }
            }
            .ledgerList()
            .navigationTitle(transaction == nil ? "Add transaction" : "Edit transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!store.isReady)
                }
            }
            .confirmationDialog("Delete this transaction?", isPresented: $confirmDeletion) {
                Button("Delete transaction", role: .destructive) { delete() }
            }
        }
        .tint(Theme.accent)
    }

    private var balanceEffect: String {
        switch category {
        case .paymentReceived: return "Reduces the amount owed."
        case .additionalCompensation, .reimbursableExpense: return "Adds to the amount owed."
        case .nonReimbursableExpense: return "Recorded separately from the amount owed."
        }
    }

    private func save() {
        guard let cents = ViewFormat.parseCents(amount) else {
            error = "Enter a USD amount with up to two decimal places."
            return
        }
        do {
            let entry = FinancialTransaction(
                id: transaction?.id ?? UUID(), day: LedgerDay(containing: date, calendar: Self.civilCalendar),
                category: category, description: description, amountCents: cents,
                notes: notes.isEmpty ? nil : notes, legacyShiftID: transaction?.legacyShiftID
            )
            try store.upsert(entry, replacing: transaction)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func delete() {
        guard let transaction else { return }
        do {
            try store.delete(transaction)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
