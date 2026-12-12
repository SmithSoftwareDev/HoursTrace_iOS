import SwiftUI

@MainActor
struct DailyNoteEditor: View {
    @ObservedObject var store: TimesheetStore
    @State private var revision: UUID
    let day: LedgerDay
    @Environment(\.dismiss) private var dismiss
    @State private var original: DailyNote?
    @State private var text: String
    @State private var error: String?
    @State private var confirmDeletion = false

    init(store: TimesheetStore, day: LedgerDay) {
        self.store = store
        _revision = State(initialValue: store.revision)
        self.day = day
        let note = store.document.dailyNote(for: day)
        _original = State(initialValue: note)
        _text = State(initialValue: note?.text ?? "")
    }

    private var hasChanges: Bool { text != (original?.text ?? "") }

    var body: some View {
        NavigationStack {
            Form {
                Section(day.isoDate) {
                    TextField("Workday notes", text: $text, axis: .vertical).lineLimit(4...10)
                }
                if original != nil {
                    Button("Delete note", role: .destructive) { confirmDeletion = true }
                }
            }
            .ledgerList()
            .navigationTitle("Daily note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseEditorButton(hasChanges: hasChanges) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!store.isReady)
                }
            }
            .confirmationDialog("Delete this daily note?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Delete note", role: .destructive) { delete() }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .editorError($error)
        .tint(Theme.accent)
    }

    private func save() {
        do {
            try store.upsert(DailyNote(day: day, text: text), replacing: original, revision: revision)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func delete() {
        guard let original else { return }
        do {
            try store.delete(original, revision: revision)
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

@MainActor
struct TransactionEditor: View {
    @ObservedObject var store: TimesheetStore
    @State private var revision: UUID
    let transaction: FinancialTransaction?
    @Environment(\.dismiss) private var dismiss
    @State private var entryID: UUID
    @State private var initialDay: LedgerDay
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
        _revision = State(initialValue: store.revision)
        self.transaction = transaction
        _entryID = State(initialValue: transaction?.id ?? UUID())
        _initialDay = State(initialValue: transaction?.day ?? defaultDay)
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
                if transaction != nil {
                    Button("Delete transaction", role: .destructive) { confirmDeletion = true }
                }
            }
            .ledgerList()
            .navigationTitle(transaction == nil ? "Add transaction" : "Edit transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseEditorButton(hasChanges: hasChanges) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!store.isReady)
                }
            }
            .confirmationDialog("Delete this transaction?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Delete transaction", role: .destructive) { delete() }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .editorError($error)
        .tint(Theme.accent)
    }

    private var hasChanges: Bool {
        LedgerDay(containing: date, calendar: Self.civilCalendar) != initialDay ||
            category != (transaction?.category ?? .paymentReceived) ||
            description != (transaction?.description ?? "") ||
            amount != (transaction.map { ViewFormat.rateText($0.amountCents) } ?? "") ||
            notes != (transaction?.notes ?? "")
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
                id: entryID, day: LedgerDay(containing: date, calendar: Self.civilCalendar),
                category: category, description: description, amountCents: cents,
                notes: notes.isEmpty ? nil : notes, legacyShiftID: transaction?.legacyShiftID
            )
            try store.upsert(entry, replacing: transaction, revision: revision)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func delete() {
        guard let transaction else { return }
        do {
            try store.delete(transaction, revision: revision)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
