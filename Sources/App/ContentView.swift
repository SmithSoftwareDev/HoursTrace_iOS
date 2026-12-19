import SwiftUI

enum LedgerEditor: Identifiable {
    case shift(Date, Shift?, id: UUID = UUID())
    case note(LedgerDay, id: UUID = UUID())
    case transaction(FinancialTransaction?, id: UUID = UUID())

    var id: UUID {
        switch self {
        case let .shift(_, _, id), let .note(_, id), let .transaction(_, id):
            return id
        }
    }

    @MainActor @ViewBuilder
    func view(in store: TimesheetStore) -> some View {
        switch self {
        case let .shift(date, shift, _):
            ShiftEditorView(store: store, existingShift: shift, suggestedDate: date)
        case let .note(day, _):
            DailyNoteEditor(store: store, day: day)
        case let .transaction(transaction, _):
            TransactionEditor(store: store, transaction: transaction,
                              defaultDay: LedgerDay(containing: Date(), calendar: store.document.calendar))
        }
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var store: TimesheetStore
    @State private var period = ReportPeriod.week
    @State private var selectedDate = Date()
    @State private var showingSettings = false
    @State private var editor: LedgerEditor?

    private var calendar: Calendar { store.document.calendar }

    var body: some View {
        NavigationStack {
            Group {
                if store.isReady {
                    HoursHomeView(document: store.document, period: $period, selectedDate: $selectedDate,
                                  onAddHours: { editor = .shift(Date(), nil) },
                                  onAddTransaction: { editor = .transaction(nil) })
                } else {
                    ContentUnavailableView {
                        Label("Ledger unavailable", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("Unlock your iPhone and retry. If needed, open Settings to restore a backup or previous local version.")
                    } actions: {
                        Button("Retry") { store.refreshFromDisk() }
                    }
                }
            }
            .navigationTitle("HoursTrace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(store: store, period: $period, selectedDate: $selectedDate)
        }
        .sheet(item: $editor) { $0.view(in: store) }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .alert("Ledger error", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

private struct HoursHomeView: View {
    let document: TimesheetDocument
    @Binding var period: ReportPeriod
    @Binding var selectedDate: Date
    let onAddHours: () -> Void
    let onAddTransaction: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize = 58.0

    var body: some View {
        let report = TimeMath.report(document, period: period, containing: selectedDate)
        ScrollView {
            VStack(spacing: 22) {
                PeriodControls(period: $period, selectedDate: $selectedDate,
                               range: report.range, calendar: document.calendar)

                VStack(spacing: 10) {
                    VStack(spacing: 8) {
                        Text("Hours worked")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.secondary)
                        if report.pendingBreakMinutes > 0 {
                            Text("Up to")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondary)
                        }
                        Text(ViewFormat.duration(report.workedMinutes))
                            .font(.system(size: totalSize, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    Text("Estimated wages \(ViewFormat.money(report.earnedCents))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.secondary)
                    EstimateNotes(report: report)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 30)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 24))

                Button(action: onAddHours) {
                    Label("Add Hours", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .padding(.horizontal, 12)
                        .foregroundStyle(Theme.background)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 18))
            }
            .frame(maxWidth: 540)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            Button(action: onAddTransaction) {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .background(Theme.surface, in: Circle())
                    .overlay { Circle().strokeBorder(Theme.accent.opacity(0.3)) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Add transaction")
            .accessibilityHint("Record a payment, additional compensation, or an expense")
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background { Theme.background.ignoresSafeArea() }
    }
}

struct ReportDetailsView: View {
    let document: TimesheetDocument
    @Binding var period: ReportPeriod
    @Binding var selectedDate: Date

    var body: some View {
        let allTime = TimeMath.report(document, period: .all, containing: selectedDate)
        let report = period == .all ? allTime : TimeMath.report(document, period: period, containing: selectedDate)
        List {
            Section {
                PeriodControls(period: $period, selectedDate: $selectedDate,
                               range: report.range, calendar: document.calendar)
            }

            Section {
                LabeledContent("Hours worked",
                               value: ViewFormat.worked(report.workedMinutes,
                                                        pendingBreakMinutes: report.pendingBreakMinutes))
                    .fontWeight(.semibold)
                amount("Estimated wages", report.earnedCents)
                amount("Additional compensation", report.financial.additionalCompensationCents)
                amount("Reimbursable expenses", report.financial.reimbursableExpensesCents)
                amount("Payments received", report.receivedCents)
                if period != .all {
                    amount("Period balance", report.outstandingCents).fontWeight(.semibold)
                }
                amount("Non-reimbursable expenses", report.financial.nonReimbursableExpensesCents)
            } footer: {
                EstimateNotes(report: report)
            }

            Section {
                amount("All-time outstanding", allTime.outstandingCents).fontWeight(.semibold)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Wages and balances are estimates. Each report rounds wages once. Use the all-time balance for the full ledger.")
                    if period != .all {
                        EstimateNotes(report: allTime)
                    }
                }
            }
        }
        .ledgerList()
        .navigationTitle("Summary details")
    }

    private func amount(_ title: String, _ cents: Int) -> some View {
        LabeledContent(title) {
            Text(ViewFormat.money(cents)).monospacedDigit()
        }
    }
}

private struct PeriodControls: View {
    @Binding var period: ReportPeriod
    @Binding var selectedDate: Date
    let range: DateInterval
    let calendar: Calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 4) {
            if typeSize.isAccessibilitySize {
                periodPicker.pickerStyle(.menu)
            } else {
                periodPicker.pickerStyle(.segmented)
            }
            if period != .all {
                periodNavigation(range)
            }
        }
    }

    private var periodPicker: some View {
        Picker("Summary period", selection: Binding(
            get: { period },
            set: { newPeriod in
                guard period != newPeriod else { return }
                selectedDate = Date()
                period = newPeriod
            }
        )) {
            Text("Week").tag(ReportPeriod.week)
            Text("Month").tag(ReportPeriod.month)
            Text("All time").tag(ReportPeriod.all)
        }
    }

    private func periodNavigation(_ range: DateInterval) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedDate = range.start.addingTimeInterval(-1)
            } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Previous period")
            Spacer(minLength: 0)
            Text(periodTitle(range))
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button {
                selectedDate = range.end
            } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Next period")
        }
        .buttonStyle(.borderless)
    }

    private func periodTitle(_ range: DateInterval) -> String {
        if period == .month {
            return ViewFormat.date(range.start, .dateTime.month(.wide).year(), calendar: calendar)
        }
        let last = range.end.addingTimeInterval(-1)
        let start = ViewFormat.date(range.start, .dateTime.month(.abbreviated).day(), calendar: calendar)
        let end = ViewFormat.date(last, .dateTime.month(.abbreviated).day().year(), calendar: calendar)
        return "\(start) – \(end)"
    }
}

@MainActor
struct HoursHistoryView: View {
    @ObservedObject var store: TimesheetStore
    @Binding var path: NavigationPath
    let onAddHours: (Date) -> Void
    let onEditShift: (Shift) -> Void
    let onEditNote: (LedgerDay) -> Void
    @State private var showingDatePicker = false
    @State private var pickedDate = Date()
    @State private var pendingDay: LedgerDay?

    var body: some View {
        let days = TimeMath.hoursHistory(store.document)
        let calendar = store.document.calendar
        List {
            if days.isEmpty {
                ContentUnavailableView("No hours or daily notes", systemImage: "calendar",
                                       description: Text("Add hours or use Open day to start a daily note."))
            }
            ForEach(days) { entry in
                NavigationLink(value: entry.day) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ViewFormat.day(entry.day, calendar: calendar)).font(.headline)
                        Text(ViewFormat.worked(entry.workedMinutes, pendingBreakMinutes: entry.pendingBreakMinutes))
                            .foregroundStyle(Theme.accent)
                        ForEach(entry.slices, id: \.start) { slice in
                            WorkIntervalRow(slice: slice, calendar: calendar)
                        }
                        if let note = entry.note {
                            Label {
                                Text(note.text).lineLimit(2)
                            } icon: {
                                Image(systemName: "note.text")
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .ledgerList()
        .navigationTitle("Hours history")
        .navigationDestination(for: LedgerDay.self) { day in
            detail(day)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    pickedDate = Date()
                    showingDatePicker = true
                } label: {
                    Label("Open day", systemImage: "calendar")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { onAddHours(Date()) } label: { Label("Add hours", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showingDatePicker, onDismiss: openPickedDay) {
            NavigationStack {
                Form {
                    DatePicker("Ledger date", selection: $pickedDate, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                .ledgerList()
                .navigationTitle("Open day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingDatePicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Open") {
                            pendingDay = LedgerDay(containing: pickedDate, calendar: calendar)
                            showingDatePicker = false
                        }
                    }
                }
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        }
    }

    private func openPickedDay() {
        guard let pendingDay else { return }
        path.append(pendingDay)
        self.pendingDay = nil
    }

    private func detail(_ day: LedgerDay) -> some View {
        HoursDayView(store: store, day: day, onAddHours: onAddHours,
                     onEditShift: onEditShift, onEditNote: onEditNote)
    }
}

@MainActor
private struct HoursDayView: View {
    @ObservedObject var store: TimesheetStore
    let day: LedgerDay
    let onAddHours: (Date) -> Void
    let onEditShift: (Shift) -> Void
    let onEditNote: (LedgerDay) -> Void

    var body: some View {
        let document = store.document
        let calendar = document.calendar
        let date = day.start(in: calendar)
        let report = date.map { TimeMath.report(document, period: .day, containing: $0) }
        let note = document.dailyNote(for: day)
        List {
            if let report {
                Section {
                    LabeledContent("Hours worked",
                                   value: ViewFormat.worked(report.workedMinutes,
                                                            pendingBreakMinutes: report.pendingBreakMinutes))
                    LabeledContent("Estimated wages", value: ViewFormat.money(report.earnedCents))
                } footer: {
                    EstimateNotes(report: report)
                }
            }
            if let date, let report {
                Section("Work intervals") {
                    ForEach(report.slices, id: \.start) { slice in
                        Button { onEditShift(slice.shift) } label: {
                            HStack {
                                WorkIntervalRow(slice: slice, calendar: calendar)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityHint("Opens the shift editor")
                    }
                    Button { onAddHours(date) } label: { Label("Add hours", systemImage: "plus") }
                }
            }
            Section("Daily note") {
                if let note {
                    Text(note.text)
                }
                Button { onEditNote(day) } label: {
                    Label(note == nil ? "Add daily note" : "Edit daily note", systemImage: "square.and.pencil")
                }
            }
        }
        .ledgerList()
        .navigationTitle(ViewFormat.day(day, calendar: calendar))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WorkIntervalRow: View {
    let slice: ShiftSlice
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ViewFormat.interval(slice.start, slice.end, calendar: calendar))
                .foregroundStyle(.primary)
            Text(ViewFormat.worked(slice.workedMinutes, pendingBreakMinutes: slice.pendingBreakMinutes))
                .foregroundStyle(.secondary)
            if slice.shift.start < slice.start {
                let prior = calendar.startOfDay(for: slice.start - 1)
                Text(prior < slice.day ? "Continued from previous day" : "Continued across a clock change")
                    .foregroundStyle(.secondary)
            }
            if slice.shift.end > slice.end {
                let next = calendar.startOfDay(for: slice.end)
                Text(next > slice.day ? "Continues on next day" : "Continues across a clock change")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct EstimateNotes: View {
    let report: PeriodTotals

    var body: some View {
        if report.pendingBreakMinutes > 0 || report.usesLegacyRates || report.hasUnresolvedOvertime {
            VStack(alignment: .leading, spacing: 4) {
                if report.pendingBreakMinutes > 0 {
                    Text("Up to \(report.pendingBreakMinutes) unpaid minutes await break times. Hours and wages may be overstated.")
                }
                if report.usesLegacyRates {
                    Text("Includes shifts estimated at a legacy rate.")
                }
                if report.hasUnresolvedOvertime {
                    Text("Some overtime awaits imported break times.")
                }
            }
        }
    }
}

struct CloseEditorButton: View {
    var title = "Cancel"
    let hasChanges: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        Button(title) {
            if hasChanges { confirmDiscard = true } else { dismiss() }
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }
}

extension View {
    func editorError(_ message: Binding<String?>) -> some View {
        alert("Check the ledger", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
