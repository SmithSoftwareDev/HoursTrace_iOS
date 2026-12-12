import SwiftUI

struct ShiftEditorView: View {
    @ObservedObject var store: TimesheetStore
    let existingShift: Shift?
    let suggestedDate: Date
    @Environment(\.dismiss) private var dismiss

    @State private var start: Date
    @State private var end: Date
    @State private var unpaidBreaks: [WorkBreak]
    @State private var keepsLegacyBreak: Bool
    @State private var notes: String
    @State private var showDeleteConfirmation = false
    @State private var inlineError: String?
    @State private var savedMessage: String?

    init(store: TimesheetStore, existingShift: Shift?, suggestedDate: Date) {
        self.store = store
        self.existingShift = existingShift
        self.suggestedDate = suggestedDate
        let cal = Calendar.current.ledgerCalendar
        let base = cal.startOfDay(for: suggestedDate)
        let fallbackStart = cal.date(byAdding: .hour, value: 9, to: base) ?? suggestedDate
        let fallbackEnd = cal.date(byAdding: .hour, value: 3, to: fallbackStart) ?? suggestedDate
        _start = State(initialValue: existingShift?.start ?? fallbackStart)
        _end = State(initialValue: existingShift?.end ?? fallbackEnd)
        _unpaidBreaks = State(initialValue: existingShift?.unpaidBreaks ?? [])
        _keepsLegacyBreak = State(initialValue: (existingShift?.legacyBreakMinutes ?? 0) > 0)
        _notes = State(initialValue: existingShift?.notes ?? "")
    }

    private var draft: Shift {
        Shift(id: existingShift?.id ?? UUID(), start: start, end: end,
              unpaidBreaks: unpaidBreaks, notes: notes,
              legacyBreakMinutes: keepsLegacyBreak ? (existingShift?.legacyBreakMinutes ?? 0) : 0)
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
                    HStack {
                        Text("Worked")
                        Spacer()
                        Text(previewText)
                            .foregroundStyle(Theme.accent)
                            .fontWeight(.bold)
                    }
                } header: { Text("Shift times") } footer: {
                    Text("For overnight work, set End to the following date. Hours are split at midnight.")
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
                Section {
                    Button {
                        saveShift()
                    } label: {
                        Label(existingShift == nil ? "Save shift" : "Save changes",
                              systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .fontWeight(.bold)
                    .disabled(!store.isReady)
                    if existingShift == nil {
                        Button { saveShift(addAnother: true) } label: {
                            Label("Save & add another", systemImage: "plus.circle")
                                .frame(maxWidth: .infinity)
                        }.disabled(!store.isReady)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(existingShift == nil ? "Add Shift" : "Edit Shift")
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
            }
            .confirmationDialog("Delete this shift permanently?", isPresented: $showDeleteConfirmation) {
                Button("Delete Shift", role: .destructive) { deleteShift() }
            } message: {
                Text("Your other shifts will remain saved.")
            }
        }
        .environment(\.calendar, Calendar.current.ledgerCalendar)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func saveShift(addAnother: Bool = false) {
        inlineError = nil
        savedMessage = nil
        do {
            let shift = draft
            try store.upsert(shift, replacing: existingShift)
            if addAnother {
                let cal = Calendar.current.ledgerCalendar
                let day = cal.startOfDay(for: shift.start)
                // Remain on the same day, with an adjacent-time suggestion when possible.
                let nextStart = cal.isDate(shift.end, inSameDayAs: shift.start) ? shift.end : (cal.date(byAdding: .hour, value: 9, to: day) ?? day)
                start = nextStart
                end = cal.date(byAdding: .hour, value: 3, to: nextStart) ?? nextStart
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
        if let alternate = TimeMath.alternateOccurrence(of: value) {
            let occurrence = alternate > value ? "second" : "first"
            Button("Use \(occurrence) occurrence of \(label.lowercased()) time") {
                selection.wrappedValue = alternate
            }.buttonStyle(.borderless)
        }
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
