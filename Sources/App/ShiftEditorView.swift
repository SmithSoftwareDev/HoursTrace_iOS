import SwiftUI

struct ShiftEditorView: View {
    @ObservedObject var store: TimesheetStore
    let existingShift: Shift?
    let suggestedDate: Date
    @Environment(\.dismiss) private var dismiss

    @State private var start: Date
    @State private var end: Date
    @State private var breakMinutes: String
    @State private var received: String
    @State private var notes: String
    @State private var showDeleteConfirmation = false
    @State private var inlineError: String?
    @State private var savedMessage: String?

    init(store: TimesheetStore, existingShift: Shift?, suggestedDate: Date) {
        self.store = store
        self.existingShift = existingShift
        self.suggestedDate = suggestedDate
        let cal = Calendar.current
        let base = cal.startOfDay(for: suggestedDate)
        let fallbackStart = cal.date(byAdding: .hour, value: 9, to: base) ?? suggestedDate
        let fallbackEnd = cal.date(byAdding: .hour, value: 3, to: fallbackStart) ?? suggestedDate
        _start = State(initialValue: existingShift?.start ?? fallbackStart)
        _end = State(initialValue: existingShift?.end ?? fallbackEnd)
        _breakMinutes = State(initialValue: String(existingShift?.unpaidBreakMinutes ?? 0))
        _received = State(initialValue: ViewFormat.rateText(existingShift?.receivedCents ?? 0))
        _notes = State(initialValue: existingShift?.notes ?? "")
    }

    private var previewText: String {
        let sample = Shift(id: existingShift?.id ?? UUID(), start: start, end: end,
                           unpaidBreakMinutes: Int(breakMinutes) ?? -1, receivedCents: 0,
                           notes: notes)
        if (try? TimeMath.validate(sample)) != nil {
            return ViewFormat.duration(TimeMath.minutes(for: sample))
        }
        return "Check times and break"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("End", selection: $end, displayedComponents: [.date, .hourAndMinute])
                    HStack {
                        Text("Worked")
                        Spacer()
                        Text(previewText)
                            .foregroundStyle(Theme.accent)
                            .fontWeight(.bold)
                    }
                } header: { Text("Shift times") } footer: {
                    Text("For overnight work, set End to the following date. The shift counts toward the date it started.")
                }
                Section("Details") {
                    HStack {
                        Text("Unpaid break")
                        Spacer()
                        TextField("Minutes", text: $breakMinutes)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        Text("min").foregroundStyle(Theme.secondary)
                    }
                    HStack {
                        Text("Payment received")
                        Spacer()
                        Text("$").foregroundStyle(Theme.secondary)
                        TextField("0.00", text: $received)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 110)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes (optional)")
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
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func saveShift(addAnother: Bool = false) {
        inlineError = nil
        savedMessage = nil
        guard let breakValue = Int(breakMinutes.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            inlineError = "Enter a whole number of unpaid break minutes."
            return
        }
        guard let receivedValue = ViewFormat.parseCents(received) else {
            inlineError = "Enter a valid received amount (for example, 0.00 or 25.50)."
            return
        }
        do {
            let shift = Shift(id: existingShift?.id ?? UUID(), start: start, end: end,
                              unpaidBreakMinutes: breakValue, receivedCents: receivedValue,
                              notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
            try store.upsert(shift)
            if addAnother {
                let cal = Calendar.current
                let day = cal.startOfDay(for: shift.start)
                // Remain on the same day, with an adjacent-time suggestion when possible.
                let nextStart = cal.isDate(shift.end, inSameDayAs: shift.start) ? shift.end : (cal.date(byAdding: .hour, value: 9, to: day) ?? day)
                start = nextStart
                end = cal.date(byAdding: .hour, value: 3, to: nextStart) ?? nextStart
                breakMinutes = "0"; received = "0.00"; notes = ""
                savedMessage = "Shift saved. Enter another interval for the same date."
            } else { dismiss() }
        } catch {
            inlineError = error.localizedDescription
        }
    }

    private func deleteShift() {
        guard let id = existingShift?.id else { return }
        do {
            try store.delete(id: id)
            dismiss()
        } catch { inlineError = error.localizedDescription }
    }
}
