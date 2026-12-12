import SwiftUI
import UniformTypeIdentifiers

private struct EditorRoute: Identifiable {
    let id = UUID()
    let existingShift: Shift?
    let date: Date
}

private struct NoteRoute: Identifiable {
    let day: LedgerDay
    var id: LedgerDay { day }
}

private enum MainTab: String, CaseIterable {
    case timesheet = "Timesheet", calendar = "Calendar", reports = "Reports"
}

struct ContentView: View {
    @ObservedObject var store: TimesheetStore
    @State private var tab: MainTab = .timesheet
    @State private var selectedDate = Date()
    @State private var reportDate = Date()
    @State private var reportPeriod: ReportPeriod = .week
    @State private var editorRoute: EditorRoute?
    @State private var showSettings = false
    @State private var noteRoute: NoteRoute?
    @State private var showFinancialLedger = false
    @State private var exportFile: CSVReportFile?
    @State private var isExporting = false
    @State private var exportName = "SplitHours-timesheet"
    @State private var exportMessage: String?

    private var calendar: Calendar { store.document.calendar }
    private var settings: JobSettings { store.document.settings }
    private var week: WeekTotals { TimeMath.weekTotals(store.document, containing: selectedDate) }
    private var currentReport: PeriodTotals { TimeMath.report(store.document, period: reportPeriod, containing: reportDate) }

    var body: some View {
        Group {
            if store.isReady {
                TabView(selection: $tab) {
                    screen(title: "Timesheet", addDate: selectedDate) { weekScreen }
                        .tabItem { Label("Timesheet", systemImage: "list.bullet.rectangle") }.tag(MainTab.timesheet)
                    screen(title: "Calendar", addDate: selectedDate) { calendarScreen }
                        .tabItem { Label("Calendar", systemImage: "calendar") }.tag(MainTab.calendar)
                    screen(title: "Reports", addDate: nil) { reportsScreen }
                        .tabItem { Label("Reports", systemImage: "chart.bar.xaxis") }.tag(MainTab.reports)
                }
            } else {
                NavigationStack { storageUnavailable.navigationTitle("SplitHours") }
            }
        }
        .sheet(item: $editorRoute) { route in
            ShiftEditorView(store: store, existingShift: route.existingShift, suggestedDate: route.date)
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .sheet(item: $noteRoute) { route in
            DailyNoteEditor(store: store, day: route.day)
        }
        .sheet(isPresented: $showFinancialLedger) {
            FinancialLedgerView(store: store, defaultDay: LedgerDay(containing: reportDate, calendar: calendar))
        }
        .sheet(isPresented: $showSettings) { SettingsView(store: store) }
        .fileExporter(isPresented: $isExporting, document: exportFile, contentType: .commaSeparatedText,
                      defaultFilename: exportName) { result in
            switch result {
            case .success: exportMessage = "CSV exported to your selected Files location."
            case .failure(let error): store.showError(error)
            }
        }
        .alert("SplitHours", isPresented: Binding(
            get: { store.errorMessage != nil || exportMessage != nil },
            set: { if !$0 { store.errorMessage = nil; exportMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil; exportMessage = nil }
        } message: { Text(store.errorMessage ?? exportMessage ?? "") }
    }

    private func screen<Content: View>(title: String, addDate: Date?, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                content().padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings and backups")
                }
                if let addDate {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { addShift(addDate) } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                            .accessibilityLabel("Add shift")
                    }
                }
            }
        }
    }

    private var storageUnavailable: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.largeTitle).foregroundStyle(Theme.accent)
            Text("Saved data needs attention").font(.title2.bold())
            Text("New entries are disabled until your working file is repaired or restored. Your existing file has not been overwritten.")
                .foregroundStyle(Theme.secondary)
            Button("Open backup and recovery") { showSettings = true }.buttonStyle(.borderedProminent)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
    }

    private func addShift(_ date: Date) {
        editorRoute = EditorRoute(existingShift: nil, date: date)
    }

    private var weekScreen: some View {
        let week = self.week
        let report = week.report
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.jobName).font(.title2.bold())
                    Text("Default rate \(ViewFormat.money(settings.hourlyRateCents))/hour").font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button("Today") { selectedDate = Date() }.font(.subheadline.weight(.semibold))
            }
            rangeSelector(title: rangeTitle(report.range), previous: { moveSelected(.day, -7) }, next: { moveSelected(.day, 7) })
            summary(report)
            Button { addShift(selectedDate) } label: {
                Label("Add Shift", systemImage: "plus").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .foregroundStyle(Theme.background)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 13))
            }.buttonStyle(.plain)
            Text("YOUR WEEK").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(Theme.secondary)
            VStack(spacing: 0) {
                ForEach(week.days, id: \.date) { day in
                    dayGroup(day.date, slices: day.slices, allowsAdding: true)
                    if day.date != week.days.last?.date { Divider().padding(.leading, 12) }
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Button { reportDate = selectedDate; reportPeriod = .week; tab = .reports } label: {
                HStack { Label("View weekly report", systemImage: "chart.bar"); Spacer(); Image(systemName: "chevron.right") }
                    .font(.subheadline.weight(.medium)).padding(13)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
        }
    }

    private func moveSelected(_ component: Calendar.Component, _ amount: Int) {
        if component == .day {
            selectedDate = TimeMath.dayBoundary(amount, from: selectedDate, calendar: calendar)
        } else if let next = calendar.date(byAdding: component, value: amount, to: selectedDate) {
            selectedDate = next
        }
    }

    private var calendarScreen: some View {
        let monthReport = TimeMath.report(store.document, period: .month, containing: selectedDate)
        let month = monthReport.range
        let dayReport = TimeMath.report(store.document, period: .day, containing: selectedDate)
        let count = calendar.range(of: .day, in: .month, for: month.start)?.count ?? 0
        let firstWeekday = settings.weekStartsMonday ? 2 : 1
        let offset = (calendar.component(.weekday, from: month.start) - firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)
        let grouped = Dictionary(grouping: monthReport.slices, by: \.day)
        let noteDays = Set(monthReport.dailyNotes.map(\.day))
        let day = LedgerDay(containing: selectedDate, calendar: calendar)
        let note = store.document.dailyNote(for: day)
        return VStack(alignment: .leading, spacing: 15) {
            rangeSelector(title: formatted(month.start, .dateTime.month(.wide).year()),
                          previous: { moveSelected(.month, -1) }, next: { moveSelected(.month, 1) })
            TintedCard {
                VStack(spacing: 8) {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(0..<7) { index in
                            Text(symbols[(firstWeekday - 1 + index) % 7]).font(.caption.bold()).foregroundStyle(Theme.secondary)
                        }
                        ForEach(0..<(offset + count), id: \.self) { index in
                            if index < offset {
                                Color.clear.frame(height: 46).accessibilityHidden(true)
                            } else if let date = calendarDate(index - offset + 1, in: month.start) {
                                let slices = grouped[calendar.startOfDay(for: date)] ?? []
                                let minutes = slices.reduce(0) { $0 + $1.workedMinutes }
                                let hasPendingBreak = slices.contains { $0.pendingBreakMinutes > 0 }
                                calendarCell(date, minutes: minutes, hasPendingBreak: hasPendingBreak,
                                             hasNote: noteDays.contains(LedgerDay(containing: date, calendar: calendar)))
                            } else {
                                Color.clear.frame(height: 46).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Month total").font(.caption).foregroundStyle(Theme.secondary)
                    Text(ViewFormat.worked(monthReport.workedMinutes, pendingBreakMinutes: monthReport.pendingBreakMinutes)).font(.headline.monospacedDigit())
                }
                Spacer()
                Text(ViewFormat.money(monthReport.earnedCents)).font(.title3.bold()).foregroundStyle(Theme.accent)
            }.padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            allocationNotice(monthReport)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatted(selectedDate, .dateTime.weekday(.wide).month(.abbreviated).day())).font(.headline)
                    Text("\(ViewFormat.worked(dayReport.workedMinutes, pendingBreakMinutes: dayReport.pendingBreakMinutes)) · \(ViewFormat.money(dayReport.earnedCents))")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button { addShift(selectedDate) } label: { Label("Add", systemImage: "plus") }.buttonStyle(.bordered)
            }
            VStack(spacing: 0) {
                if dayReport.rows.isEmpty {
                    Text("No shifts on this date").font(.subheadline).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
                ForEach(dayReport.slices) { slice in
                    shiftRow(slice)
                    if slice.id != dayReport.slices.last?.id { Divider().padding(.leading, 12) }
                }
            }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            allocationNotice(dayReport)
            if let note {
                Text(note.text).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { noteRoute = NoteRoute(day: day) } label: {
                Label(note == nil ? "Add daily note" : "Edit daily note", systemImage: "note.text")
            }.buttonStyle(.bordered)
            Button("Jump to today") { selectedDate = Date() }.font(.subheadline.weight(.semibold))
        }
    }

    private func calendarDate(_ day: Int, in month: Date) -> Date? {
        var components = calendar.dateComponents([.year, .month], from: month)
        components.day = day
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == day else {
            return nil
        }
        return date
    }

    private func calendarCell(_ date: Date, minutes: Int, hasPendingBreak: Bool, hasNote: Bool) -> some View {
        let chosen = calendar.isDate(date, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(date)
        return Button { selectedDate = date } label: {
            VStack(spacing: 3) {
                HStack(spacing: 2) {
                    Text(formatted(date, .dateTime.day())).font(.subheadline.weight(chosen || today ? .bold : .medium))
                    if hasNote { Circle().frame(width: 4, height: 4) }
                }
                Text(minutes == 0 ? "–" : (hasPendingBreak ? "≤" : "") + compactDuration(minutes))
                    .font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(chosen ? Theme.background : (minutes > 0 || today ? Theme.accent : Theme.secondary))
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(chosen ? Theme.accent : (minutes > 0 ? Theme.elevated : Color.clear), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
        .accessibilityLabel("\(formatted(date, .dateTime.weekday(.wide).month(.wide).day().year())), \(ViewFormat.worked(minutes, pendingBreakMinutes: hasPendingBreak ? 1 : 0))\(hasNote ? ", daily note" : "")")
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private func compactDuration(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    private var reportsScreen: some View {
        let report = currentReport
        let dayGroups = Dictionary(grouping: report.slices, by: \.day)
        let daysWorked = dayGroups.values.filter { slices in slices.contains { $0.workedMinutes > 0 } }.count
        return VStack(alignment: .leading, spacing: 15) {
            Picker("Report period", selection: $reportPeriod) {
                ForEach(ReportPeriod.allCases) { period in Text(period.rawValue).tag(period) }
            }.pickerStyle(.segmented)
            if reportPeriod != .all {
                rangeSelector(title: rangeTitle(report.range), previous: { moveReport(-1) }, next: { moveReport(1) })
            }
            if reportPeriod == .payPeriod && settings.payPeriodAnchor == nil {
                Text("Default two-week cycle. Set your employer's pay-period start in Settings.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            summary(report)
            TintedCard {
                VStack(spacing: 12) {
                    detailLine("Regular time", ViewFormat.duration(report.regularMinutes))
                    detailLine("Overtime", ViewFormat.duration(report.overtimeMinutes))
                    detailLine("Days with recorded work", "\(daysWorked)")
                    detailLine("Shift records", "\(report.shiftCount)")
                    Divider()
                    detailLine("Additional compensation", ViewFormat.money(report.financial.additionalCompensationCents))
                    detailLine("Reimbursable expenses", ViewFormat.money(report.financial.reimbursableExpensesCents))
                    detailLine("Non-reimbursable expenses", ViewFormat.money(report.financial.nonReimbursableExpensesCents))
                    detailLine("Payments received", ViewFormat.money(report.receivedCents))
                }
            }
            Button { showFinancialLedger = true } label: {
                Label("Financial ledger", systemImage: "list.bullet")
            }.buttonStyle(.bordered)
            Button { prepareCSV() } label: {
                Label(reportPeriod == .all ? "Export all records as CSV" : "Export CSV", systemImage: "square.and.arrow.up").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .foregroundStyle(Theme.background).background(Theme.accent, in: RoundedRectangle(cornerRadius: 13))
            }.buttonStyle(.plain)
            Text("Recorded shifts").font(.headline)
            if report.rows.isEmpty {
                Text("No shifts in this period").font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(dayGroups.keys.sorted(), id: \.self) { day in
                        dayGroup(day, slices: dayGroups[day] ?? [], allowsAdding: false)
                        Divider().padding(.leading, 12)
                    }
                }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func moveReport(_ direction: Int) {
        let r = currentReport.range
        if direction > 0 { reportDate = r.end }
        else { reportDate = calendar.date(byAdding: .day, value: -1, to: r.start) ?? r.start }
    }

    private func prepareCSV() {
        store.refreshFromDisk()
        guard store.isReady else { return }
        let report = currentReport
        exportFile = CSVReportFile(contents: TimeMath.csvReport(store.document, report: report))
        let startDay = LedgerDay(containing: report.range.start, calendar: calendar)
        exportName = reportPeriod == .all ? "SplitHours-all-records" : "SplitHours-\(startDay.isoDate)"
        isExporting = true
    }

    private func formatted(_ date: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private func rangeTitle(_ range: DateInterval) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.start
        if calendar.isDate(range.start, inSameDayAs: last) { return formatted(range.start, .dateTime.month(.abbreviated).day().year()) }
        return "\(formatted(range.start, .dateTime.month(.abbreviated).day())) – \(formatted(last, .dateTime.month(.abbreviated).day().year()))"
    }

    private func rangeSelector(title: String, previous: @escaping () -> Void, next: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: previous) { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Previous period")
            Spacer(minLength: 0)
            Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button(action: next) { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Next period")
        }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 13))
    }

    private func summary(_ report: PeriodTotals) -> some View {
        TintedCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("HOURS WORKED").font(.caption2.bold()).tracking(0.7).foregroundStyle(Theme.secondary)
                        Text(ViewFormat.worked(report.workedMinutes, pendingBreakMinutes: report.pendingBreakMinutes)).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 5) {
                        Text("EST. WAGES").font(.caption2.bold()).tracking(0.7).foregroundStyle(Theme.secondary)
                        Text(ViewFormat.money(report.earnedCents)).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(Theme.accent).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                }
                Divider()
                HStack {
                    Text("\(report.shiftCount) shifts · \(ViewFormat.duration(report.overtimeMinutes)) OT")
                    Spacer()
                    Text("Before taxes")
                }.font(.caption).foregroundStyle(Theme.secondary)
                detailLine(report.period == .all ? "All-time balance" : "Period balance",
                           ViewFormat.money(report.outstandingCents)).font(.subheadline)
                if report.period != .all {
                    Text("Wages are rounded per report. Use All for the ledger balance.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                allocationNotice(report)
            }
        }
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(Theme.secondary); Spacer(); Text(value).monospacedDigit().fontWeight(.medium) }
    }

    @ViewBuilder
    private func allocationNotice(_ report: PeriodTotals) -> some View {
        if report.pendingBreakMinutes > 0 {
            Text("Up to \(report.pendingBreakMinutes) unpaid minutes are pending because an imported break has no times. Hours, estimated wages and the balance may be overstated until you enter the break times.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        if report.usesLegacyRates {
            Text("Includes shifts estimated using the default rate saved in an older ledger.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        if report.hasUnresolvedOvertime {
            Text("Some overtime is pending until the imported break times are entered.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    private func dayGroup(_ date: Date, slices: [ShiftSlice], allowsAdding: Bool) -> some View {
        let minutes = slices.reduce(0) { $0 + $1.workedMinutes }
        let pending = slices.reduce(0) { $0 + $1.pendingBreakMinutes }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(formatted(date, .dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(ViewFormat.worked(minutes, pendingBreakMinutes: pending))
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(minutes > 0 ? Theme.accent : Theme.secondary)
                if allowsAdding {
                    Button { addShift(date) } label: { Image(systemName: "plus.circle").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel("Add shift on \(formatted(date, .dateTime.weekday(.wide).month(.wide).day().year()))")
                }
            }.padding(.leading, 13).padding(.trailing, allowsAdding ? 3 : 13).frame(minHeight: 46)
            ForEach(slices) { shiftRow($0) }
        }
    }

    private func shiftRow(_ slice: ShiftSlice) -> some View {
        let shift = slice.shift
        let details = [
            shift.start < slice.start ? "Continued shift" : (shift.end > slice.end ? "Overnight shift" : ""),
            slice.pendingBreakMinutes > 0 ? "Break time pending" :
                (slice.unpaidBreakMinutes > 0 ? "\(slice.unpaidBreakMinutes)m break" : ""),
            shift.notes
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            editorRoute = EditorRoute(existingShift: shift, date: shift.start)
        } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(formatted(slice.start, .dateTime.hour().minute())) – \(formatted(slice.end, .dateTime.hour().minute()))")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.foreground)
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Text(ViewFormat.worked(slice.workedMinutes, pendingBreakMinutes: slice.pendingBreakMinutes))
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 11).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
