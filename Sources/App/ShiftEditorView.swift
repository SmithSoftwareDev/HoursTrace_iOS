import SwiftUI

@MainActor
struct ShiftEditorView: View {
    @ObservedObject var store: TimesheetStore
    @State private var revision: UUID
    let existingShift: Shift?
    private let calendar: Calendar
    @Environment(\.dismiss) private var dismiss

    @State private var initial: Shift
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
        _revision = State(initialValue: store.revision)
        self.existingShift = existingShift
        let cal = store.document.calendar
        self.calendar = cal
        let fallbackStart = cal.date(bySettingHour: 9, minute: 0, second: 0, of: suggestedDate) ?? suggestedDate
        let fallbackEnd = fallbackStart.addingTimeInterval(3 * 3600)
        _initial = State(initialValue: existingShift ?? Shift(start: fallbackStart, end: fallbackEnd))
        _start = State(initialValue: existingShift?.start ?? fallbackStart)
        _end = State(initialValue: existingShift?.end ?? fallbackEnd)
        _unpaidBreaks = State(initialValue: existingShift?.unpaidBreaks ?? [])
        _keepsLegacyBreak = State(initialValue: (existingShift?.legacyBreakMinutes ?? 0) > 0)
        _notes = State(initialValue: existingShift?.notes ?? "")
    }

    private var draft: Shift {
        Shift(id: initial.id, start: start, end: end,
              unpaidBreaks: unpaidBreaks, notes: notes,
              legacyBreakMinutes: keepsLegacyBreak ? (existingShift?.legacyBreakMinutes ?? 0) : 0,
              hourlyRate: existingShift?.hourlyRate)
    }

    private var hasChanges: Bool { draft != initial || editsHistoricalRate }
    private var awaitingEnd: Bool { savedMessage != nil && end == start }

    private var previewText: String {
        if awaitingEnd { return "Choose an end time" }
        let shift = draft
        guard (try? TimeMath.validate(shift)) != nil else { return "Check times and breaks" }
        return ViewFormat.duration(TimeMath.minutes(for: shift))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let savedMessage {
                    Text(savedMessage).foregroundStyle(Theme.accent)
                }
                Section {
                    dateTimePicker("Start", selection: $start)
                    dateTimePicker("End", selection: $end)
                    if end < start && calendar.startOfDay(for: start) == calendar.startOfDay(for: end) {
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
                    CloseEditorButton(hasChanges: hasChanges)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveShift() }
                        .fontWeight(.bold)
                        .disabled(!store.isReady || awaitingEnd)
                }
                if existingShift == nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button { saveShift(addAnother: true) } label: {
                            Label("Save & Add Another", systemImage: "plus.circle")
                        }.disabled(!store.isReady || awaitingEnd)
                    }
                }
            }
            .confirmationDialog("Delete this shift permanently?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                Button("Delete Shift", role: .destructive) { deleteShift() }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .editorError($inlineError)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func saveShift(addAnother: Bool = false) {
        inlineError = nil
        guard !awaitingEnd else { return }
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
            try store.upsert(shift, replacing: existingShift, revision: revision)
            if addAnother {
                let next = TimesheetStore.nextShift(after: shift, calendar: calendar)
                revision = store.revision
                initial = next
                start = next.start
                end = next.end
                unpaidBreaks = []
                keepsLegacyBreak = false
                notes = ""
                savedMessage = "Shift saved. Set the times for the next interval."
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
            try store.delete(existingShift, revision: revision)
            dismiss()
        } catch { inlineError = error.localizedDescription }
    }
}
