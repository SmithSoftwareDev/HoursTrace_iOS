import SwiftUI

private enum LedgerTab: Hashable {
    case overview, hours, finances
}

private enum LedgerSheet {
    case settings
    case shift(Date, Shift?)
    case note(LedgerDay)
    case transaction(FinancialTransaction?)
}

private struct SheetPresentation: Identifiable {
    let id = UUID()
    let content: LedgerSheet
}

@MainActor
struct ContentView: View {
    @ObservedObject var store: TimesheetStore
    @State private var tab = LedgerTab.overview
    @State private var hoursPath: [LedgerDay] = []
    @State private var sheet: SheetPresentation?

    private var calendar: Calendar { store.document.calendar }

    var body: some View {
        Group {
            if store.isReady {
                TabView(selection: $tab) {
                    NavigationStack {
                        OverviewView(document: store.document, onAddHours: { present(.shift(Date(), nil)) },
                                     onAddTransaction: { present(.transaction(nil)) })
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) { settingsButton }
                            }
                    }
                    .tabItem { Label("Overview", systemImage: "list.bullet.rectangle") }
                    .tag(LedgerTab.overview)

                    NavigationStack(path: $hoursPath) {
                        HoursHistoryView(store: store, path: $hoursPath,
                                         onAddHours: { present(.shift($0, nil)) },
                                         onEditShift: { present(.shift($0.start, $0)) },
                                         onEditNote: { present(.note($0)) })
                    }
                    .tabItem { Label("Hours", systemImage: "clock") }
                    .tag(LedgerTab.hours)

                    NavigationStack {
                        FinancialLedgerView(document: store.document, onEdit: { present(.transaction($0)) })
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button { present(.transaction(nil)) } label: {
                                        Label("Add transaction", systemImage: "plus")
                                    }
                                }
                            }
                    }
                    .tabItem { Label("Payments & Expenses", systemImage: "dollarsign.circle") }
                    .tag(LedgerTab.finances)
                }
            } else {
                NavigationStack {
                    ContentUnavailableView {
                        Label("Ledger unavailable", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("Unlock your iPhone and retry. If needed, open Settings to restore a backup or previous local version.")
                    } actions: {
                        Button("Retry") { store.refreshFromDisk() }
                        Button("Open Settings") { present(.settings) }.buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("SplitHours")
                }
            }
        }
        .sheet(item: $sheet) { presentation in
            switch presentation.content {
            case .settings:
                SettingsView(store: store)
            case let .shift(date, shift):
                ShiftEditorView(store: store, existingShift: shift, suggestedDate: date)
            case let .note(day):
                DailyNoteEditor(store: store, day: day)
            case let .transaction(transaction):
                TransactionEditor(store: store, transaction: transaction,
                                  defaultDay: LedgerDay(containing: Date(), calendar: calendar))
            }
        }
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

    private var settingsButton: some View {
        Button { present(.settings) } label: {
            Label("Settings and data", systemImage: "gearshape")
        }
    }

    private func present(_ content: LedgerSheet) {
        sheet = SheetPresentation(content: content)
    }
}

private struct OverviewView: View {
    let document: TimesheetDocument
    let onAddHours: () -> Void
    let onAddTransaction: () -> Void
    @State private var period = ReportPeriod.week
    @State private var selectedDate = Date()

    var body: some View {
        let allTime = TimeMath.report(document, period: .all, containing: selectedDate)
        let report = period == .all ? allTime : TimeMath.report(document, period: period, containing: selectedDate)
        List {
            Section {
                Button(action: onAddHours) {
                    Label("Add hours", systemImage: "plus.circle.fill")
                }.fontWeight(.semibold)
                Button(action: onAddTransaction) {
                    Label("Add transaction", systemImage: "plus")
                }
            }

            Section {
                Picker("Summary period", selection: $period) {
                    Text("Week").tag(ReportPeriod.week)
                    Text("Month").tag(ReportPeriod.month)
                    Text("All time").tag(ReportPeriod.all)
                }
                .pickerStyle(.segmented)
                if period != .all {
                    periodNavigation(report.range)
                }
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
        .navigationTitle("Overview")
        .onChange(of: period) { _, _ in selectedDate = Date() }
    }

    private func amount(_ title: String, _ cents: Int) -> some View {
        LabeledContent(title) {
            Text(ViewFormat.money(cents)).monospacedDigit()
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
        let calendar = document.calendar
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
private struct HoursHistoryView: View {
    @ObservedObject var store: TimesheetStore
    @Binding var path: [LedgerDay]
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
        .navigationTitle("Hours")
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
