import SwiftUI
import UniformTypeIdentifiers

private struct EditorRoute: Identifiable {
    let id = UUID()
    let existingShift: Shift?
    let date: Date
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
    @State private var exportFile: CSVReportFile?
    @State private var isExporting = false
    @State private var exportName = "SplitHours-timesheet"
    @State private var exportMessage: String?

    private var calendar: Calendar { .current }
    private var settings: JobSettings { store.document.settings }
    private var week: WeekTotals { TimeMath.weekTotals(store.document, containing: selectedDate, calendar: calendar) }
    private var weeklyReport: PeriodTotals { TimeMath.report(store.document, period: .week, containing: selectedDate, calendar: calendar) }
    private var currentReport: PeriodTotals { TimeMath.report(store.document, period: reportPeriod, containing: reportDate, calendar: calendar) }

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
        let report = weeklyReport
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.jobName).font(.title2.bold())
                    Text("\(ViewFormat.money(settings.hourlyRateCents))/hour").font(.footnote).foregroundStyle(Theme.secondary)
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
                    dayGroup(day.date, shifts: day.shifts, minutes: day.workedMinutes, isCalendar: false)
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
        if let next = calendar.date(byAdding: component, value: amount, to: selectedDate) { selectedDate = next }
    }

    private var calendarScreen: some View {
        let month = ReportPeriod.month.range(containing: selectedDate, settings: settings, calendar: calendar)
        let monthReport = TimeMath.report(store.document, period: .month, containing: selectedDate, calendar: calendar)
        let dayReport = TimeMath.report(store.document, period: .day, containing: selectedDate, calendar: calendar)
        let count = calendar.range(of: .day, in: .month, for: month.start)?.count ?? 0
        let firstWeekday = settings.weekStartsMonday ? 2 : 1
        let offset = (calendar.component(.weekday, from: month.start) - firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)
        let grouped = Dictionary(grouping: monthReport.rows, by: { calendar.startOfDay(for: $0.shift.start) })
        return VStack(alignment: .leading, spacing: 15) {
            rangeSelector(title: month.start.formatted(.dateTime.month(.wide).year()),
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
                            } else if let date = calendar.date(byAdding: .day, value: index - offset, to: month.start) {
                                let minutes = (grouped[date] ?? []).reduce(0) { $0 + $1.workedMinutes }
                                calendarCell(date, minutes: minutes)
                            }
                        }
                    }
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Month total").font(.caption).foregroundStyle(Theme.secondary)
                    Text(ViewFormat.duration(monthReport.workedMinutes)).font(.headline.monospacedDigit())
                }
                Spacer()
                Text(ViewFormat.money(monthReport.earnedCents)).font(.title3.bold()).foregroundStyle(Theme.accent)
            }.padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(.headline)
                    Text("\(ViewFormat.duration(dayReport.workedMinutes)) · \(ViewFormat.money(dayReport.earnedCents))")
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
                ForEach(dayReport.rows, id: \.shift.id) { row in
                    shiftRow(row.shift)
                    if row.shift.id != dayReport.rows.last?.shift.id { Divider().padding(.leading, 12) }
                }
            }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            Button("Jump to today") { selectedDate = Date() }.font(.subheadline.weight(.semibold))
        }
    }

    private func calendarCell(_ date: Date, minutes: Int) -> some View {
        let chosen = calendar.isDate(date, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(date)
        return Button { selectedDate = date } label: {
            VStack(spacing: 3) {
                Text(date.formatted(.dateTime.day())).font(.subheadline.weight(chosen || today ? .bold : .medium))
                Text(minutes == 0 ? "–" : compactDuration(minutes))
                    .font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(chosen ? Theme.background : (minutes > 0 || today ? Theme.accent : Theme.secondary))
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(chosen ? Theme.accent : (minutes > 0 ? Theme.elevated : Color.clear), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(ViewFormat.duration(minutes))")
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private func compactDuration(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    private var reportsScreen: some View {
        let report = currentReport
        let dayGroups = Dictionary(grouping: report.rows, by: { calendar.startOfDay(for: $0.shift.start) })
        return VStack(alignment: .leading, spacing: 15) {
            Picker("Report period", selection: $reportPeriod) {
                ForEach(ReportPeriod.allCases) { period in Text(period.rawValue).tag(period) }
            }.pickerStyle(.segmented)
            rangeSelector(title: rangeTitle(report.range), previous: { moveReport(-1) }, next: { moveReport(1) })
            if reportPeriod == .payPeriod && settings.payPeriodAnchor == nil {
                Text("Default two-week cycle. Set your employer's pay-period start in Settings.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            summary(report)
            TintedCard {
                VStack(spacing: 12) {
                    detailLine("Regular time", ViewFormat.duration(report.regularMinutes))
                    detailLine("Overtime", ViewFormat.duration(report.overtimeMinutes))
                    detailLine("Days worked", "\(dayGroups.count)")
                    detailLine("Shift records", "\(report.rows.count)")
                    Divider()
                    detailLine("Payment received", ViewFormat.money(report.receivedCents))
                    detailLine("Remaining balance", ViewFormat.money(report.outstandingCents))
                }
            }
            Button { prepareCSV() } label: {
                Label("Export CSV", systemImage: "square.and.arrow.up").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .foregroundStyle(Theme.background).background(Theme.accent, in: RoundedRectangle(cornerRadius: 13))
            }.buttonStyle(.plain)
            Text("Recorded shifts").font(.headline)
            if report.rows.isEmpty {
                Text("No shifts in this period").font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(dayGroups.keys.sorted(), id: \.self) { day in
                        let rows = dayGroups[day] ?? []
                        dayGroup(day, shifts: rows.map(\.shift), minutes: rows.reduce(0) { $0 + $1.workedMinutes }, isCalendar: true)
                        Divider().padding(.leading, 12)
                    }
                }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            }
            Text("Pay is estimated at your current rate. Weekly overtime is allocated to shifts in order; overnight work belongs to its start date. No history paywall.")
                .font(.footnote).foregroundStyle(Theme.secondary)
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
        exportFile = CSVReportFile(contents: TimeMath.csvReport(store.document, report: report, calendar: calendar))
        let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd"
        exportName = "SplitHours-\(fmt.string(from: report.range.start))"
        isExporting = true
    }

    private func rangeTitle(_ range: DateInterval) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.start
        if calendar.isDate(range.start, inSameDayAs: last) { return range.start.formatted(.dateTime.month(.abbreviated).day().year()) }
        return "\(range.start.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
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
                        Text(ViewFormat.duration(report.workedMinutes)).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 5) {
                        Text("EST. EARNED").font(.caption2.bold()).tracking(0.7).foregroundStyle(Theme.secondary)
                        Text(ViewFormat.money(report.earnedCents)).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(Theme.accent).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                }
                Divider()
                HStack {
                    Text("\(report.rows.count) shifts · \(ViewFormat.duration(report.overtimeMinutes)) OT")
                    Spacer()
                    Text("Before taxes")
                }.font(.caption).foregroundStyle(Theme.secondary)
                if report.receivedCents != 0 {
                    detailLine("Remaining balance", ViewFormat.money(report.outstandingCents)).font(.subheadline)
                }
            }
        }
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(Theme.secondary); Spacer(); Text(value).monospacedDigit().fontWeight(.medium) }
    }

    private func dayGroup(_ date: Date, shifts: [Shift], minutes: Int, isCalendar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(ViewFormat.duration(minutes)).font(.subheadline.monospacedDigit().weight(.medium)).foregroundStyle(minutes > 0 ? Theme.accent : Theme.secondary)
                if !isCalendar {
                    Button { addShift(date) } label: { Image(systemName: "plus.circle").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel("Add shift on \(date.formatted(date: .complete, time: .omitted))")
                }
            }.padding(.leading, 13).padding(.trailing, isCalendar ? 13 : 3).frame(minHeight: 46)
            ForEach(shifts) { shift in shiftRow(shift) }
        }
    }

    private func shiftRow(_ shift: Shift) -> some View {
        Button {
            editorRoute = EditorRoute(existingShift: shift, date: shift.start)
        } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(shift.start.formatted(date: .omitted, time: .shortened)) – \(shift.end.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.foreground)
                    if !calendar.isDate(shift.start, inSameDayAs: shift.end) || shift.unpaidBreakMinutes > 0 || !shift.notes.isEmpty {
                        Text([!calendar.isDate(shift.start, inSameDayAs: shift.end) ? "Next day" : "", shift.unpaidBreakMinutes > 0 ? "\(shift.unpaidBreakMinutes)m break" : "", shift.notes].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Text(ViewFormat.duration(TimeMath.minutes(for: shift))).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 11).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
