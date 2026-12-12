import SwiftUI

struct ShiftEditorView: View {
    @ObservedObject var store: TimesheetStore
    let existingShift: Shift?
    private let calendar: Calendar
    @Environment(\.dismiss) private var dismiss

    @State private var start: Date
    @State private var end: Date
    @State private var unpaidBreaks: [WorkBreak]
    @State private var keepsLegacyBreak: Bool
    @State private var notes: String
    @State private var editsHistoricalRate = false
    @State private var historicalRate = ""
    @State private var showDeleteConfirmation = false
    @State private var inlineError: String?
    @State private var savedMessage: String?

    init(store: TimesheetStore, existingShift: Shift?, suggestedDate: Date) {
        self.store = store
        self.existingShift = existingShift
        let cal = store.document.calendar
        self.calendar = cal
        let fallbackStart = cal.date(bySettingHour: 9, minute: 0, second: 0, of: suggestedDate) ?? suggestedDate
        let fallbackEnd = fallbackStart.addingTimeInterval(3 * 3600)
        _start = State(initialValue: existingShift?.start ?? fallbackStart)
        _end = State(initialValue: existingShift?.end ?? fallbackEnd)
        _unpaidBreaks = State(initialValue: existingShift?.unpaidBreaks ?? [])
        _keepsLegacyBreak = State(initialValue: (existingShift?.legacyBreakMinutes ?? 0) > 0)
        _notes = State(initialValue: existingShift?.notes ?? "")
    }

    private var draft: Shift {
        Shift(id: existingShift?.id ?? UUID(), start: start, end: end,
              unpaidBreaks: unpaidBreaks, notes: notes,
              legacyBreakMinutes: keepsLegacyBreak ? (existingShift?.legacyBreakMinutes ?? 0) : 0,
              hourlyRate: existingShift?.hourlyRate)
    }

    private var previewText: String {
        let shift = draft
        guard (try? TimeMath.validate(shift)) != nil else { return "Check times and breaks" }
        return ViewFormat.duration(TimeMath.minutes(for: shift))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    dateTimePicker("Start", selection: $start)
                    dateTimePicker("End", selection: $end)
                    if end <= start && calendar.isDate(start, inSameDayAs: end) {
                        Button("Move end to next day") { moveEndToNextDay() }
                    }
                    LabeledContent("Worked") {
                        Text(previewText).foregroundStyle(Theme.accent).fontWeight(.semibold)
                    }
                } header: { Text("Shift times") } footer: {
                    Text("Times use \(calendar.timeZone.identifier). For overnight work, set End to the following date.")
                }
                Section("Unpaid breaks") {
                    if keepsLegacyBreak {
                        Text("\(existingShift?.legacyBreakMinutes ?? 0) minutes imported without times")
                        Button("Replace legacy break with times") {
                            keepsLegacyBreak = false
                            addBreak()
                        }
                    } else {
                        ForEach($unpaidBreaks) { $item in
                            VStack(alignment: .leading, spacing: 8) {
                                dateTimePicker("Break start", selection: $item.start)
                                dateTimePicker("Break end", selection: $item.end)
                                Button("Remove break", role: .destructive) {
                                    let id = item.id
                                    unpaidBreaks.removeAll { $0.id == id }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button("Add unpaid break") { addBreak() }
                    }
                }
                Section("Hourly rate") {
                    if let rate = existingShift?.hourlyRate {
                        LabeledContent(rate.source == .legacyEstimate ? "Legacy estimate" : "Recorded rate",
                                       value: ViewFormat.money(rate.cents))
                        Toggle("Set historical rate", isOn: $editsHistoricalRate)
                        if editsHistoricalRate {
                            TextField("Hourly rate (USD)", text: $historicalRate).keyboardType(.decimalPad)
                            Text("Saving applies this rate to the shift’s estimated wages.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Default rate", value: ViewFormat.money(store.document.settings.hourlyRateCents))
                    }
                }
                Section("Details") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shift notes (optional)")
                        TextField("What did you work on?", text: $notes, axis: .vertical)
                            .lineLimit(2...5)
                    }
                }
                if let savedMessage {
                    Section { Text(savedMessage).foregroundStyle(Theme.accent) }
                }
                if let inlineError {
                    Section {
                        Text(inlineError)
                            .foregroundStyle(.red)
                    }
                }
                if existingShift != nil {
                    Section {
                        Button("Delete this shift", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                    }
                }
            }
            .ledgerList()
            .navigationTitle(existingShift == nil ? "Add hours" : "Edit shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveShift() }
                        .fontWeight(.bold)
                        .disabled(!store.isReady)
                }
                if existingShift == nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button { saveShift(addAnother: true) } label: {
                            Label("Save & Add Another", systemImage: "plus.circle")
                        }.disabled(!store.isReady)
                    }
                }
            }
            .confirmationDialog("Delete this shift permanently?", isPresented: $showDeleteConfirmation) {
                Button("Delete Shift", role: .destructive) { deleteShift() }
            }
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func saveShift(addAnother: Bool = false) {
        inlineError = nil
        savedMessage = nil
        do {
            guard store.document.calendar.timeZone == calendar.timeZone else {
                throw TimesheetError.invalid("The ledger time zone changed. Reopen the shift before saving.")
            }
            var shift = draft
            if editsHistoricalRate {
                guard let cents = ViewFormat.parseCents(historicalRate) else {
                    throw TimesheetError.invalid("Enter a valid historical hourly rate.")
                }
                try shift.setHourlyRate(cents)
            }
            try store.upsert(shift, replacing: existingShift)
            if addAnother {
                let cal = calendar
                let defaultStart = cal.date(bySettingHour: 9, minute: 0, second: 0, of: shift.start) ?? shift.start
                // Use an adjacent start for split shifts on the same day.
                let nextStart = cal.isDate(shift.end, inSameDayAs: shift.start) ? shift.end : defaultStart
                start = nextStart
                end = nextStart.addingTimeInterval(3 * 3600)
                unpaidBreaks = []
                keepsLegacyBreak = false
                notes = ""
                savedMessage = "Shift saved. Enter another interval for the same date."
            } else { dismiss() }
        } catch {
            inlineError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func dateTimePicker(_ label: String, selection: Binding<Date>) -> some View {
        let value = selection.wrappedValue
        DatePicker(label, selection: selection, displayedComponents: [.date, .hourAndMinute])
        if let alternate = TimeMath.alternateOccurrence(of: value, calendar: calendar) {
            let occurrence = alternate > value ? "second" : "first"
            Button("Use \(occurrence) occurrence of \(label.lowercased()) time") {
                selection.wrappedValue = alternate
            }.buttonStyle(.borderless)
        }
    }

    private func moveEndToNextDay() {
        guard let nextEnd = TimeMath.overnightEnd(start: start, end: end, calendar: calendar) else {
            inlineError = "That time does not occur on the next day. Choose an end date and time."
            return
        }
        end = nextEnd
        inlineError = nil
    }

    private func addBreak() {
        unpaidBreaks.append(WorkBreak(start: start, end: start))
    }

    private func deleteShift() {
        guard let existingShift else { return }
        do {
            try store.delete(existingShift)
            dismiss()
        } catch { inlineError = error.localizedDescription }
    }
}
