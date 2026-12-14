import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SettingsView: View {
    @ObservedObject var store: TimesheetStore
    @Binding var period: ReportPeriod
    @Binding var selectedDate: Date
    @State private var path = NavigationPath()
    @State private var editor: LedgerEditor?
    @State private var revision: UUID

    @State private var loadedSettings: JobSettings
    @State private var jobName: String
    @State private var hourlyRate: String
    @State private var weekStartsMonday: Bool
    @State private var overtimeAfter40Hours: Bool

    @State private var exportFile: LedgerExportFile?
    @State private var exportKind = ExportKind.json
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingRestore: DiskStore.Replacement?
    @State private var confirmRestore = false
    @State private var busy = false
    @State private var issue: String?
    @State private var inlineMessage: String?

    private enum Destination: Hashable {
        case history, finances, summary
    }

    private enum ExportKind {
        case json, csv

        var contentType: UTType {
            switch self {
            case .json: return .json
            case .csv: return .commaSeparatedText
            }
        }

        func filename(for day: LedgerDay) -> String {
            switch self {
            case .json: return "SplitHours-backup-\(day.isoDate)"
            case .csv: return "SplitHours-all-records-\(day.isoDate)"
            }
        }
    }

    init(store: TimesheetStore, period: Binding<ReportPeriod>, selectedDate: Binding<Date>) {
        self.store = store
        _period = period
        _selectedDate = selectedDate
        _revision = State(initialValue: store.revision)
        _loadedSettings = State(initialValue: store.document.settings)
        _jobName = State(initialValue: store.document.settings.jobName)
        _hourlyRate = State(initialValue: ViewFormat.rateText(store.document.settings.hourlyRateCents))
        _weekStartsMonday = State(initialValue: store.document.settings.weekStartsMonday)
        _overtimeAfter40Hours = State(initialValue: store.document.settings.overtimeAfter40Hours)
    }

    private var hasChanges: Bool {
        jobName != loadedSettings.jobName || hourlyRate != ViewFormat.rateText(loadedSettings.hourlyRateCents) ||
            weekStartsMonday != loadedSettings.weekStartsMonday ||
            overtimeAfter40Hours != loadedSettings.overtimeAfter40Hours
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if busy { ProgressView("Preparing file…") }
                if let inlineMessage { Text(inlineMessage) }
                if store.isReady {
                    Section("Ledger") {
                        NavigationLink(value: Destination.history) {
                            Label("Hours history", systemImage: "clock")
                        }
                        NavigationLink(value: Destination.finances) {
                            Label("Payments & expenses", systemImage: "dollarsign.circle")
                        }
                        NavigationLink(value: Destination.summary) {
                            Label("Summary details", systemImage: "list.bullet.rectangle")
                        }
                    }
                    .disabled(hasChanges)
                }
                Section {
                    TextField("Job name", text: $jobName)
                    LabeledContent("Default rate (USD)") {
                        TextField("0.00", text: $hourlyRate)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Default hourly rate in US dollars")
                    }
                    Toggle("Week starts Monday", isOn: $weekStartsMonday)
                    Toggle("Estimate overtime after 40 hours", isOn: $overtimeAfter40Hours)
                    Button("Save settings") { saveSettings() }
                        .fontWeight(.semibold)
                        .disabled(!store.isReady)
                } header: {
                    Text("Job and pay")
                } footer: {
                    Text("The default rate applies to new shifts. Changing overtime or the workweek start can recalculate historical overtime.")
                }
                .disabled(!store.isReady)
                Section {
                    Button {
                        prepareExport(.json)
                    } label: {
                        Label("Export JSON backup", systemImage: "square.and.arrow.up")
                    }
                    .disabled(!store.isReady)
                    Button {
                        prepareExport(.csv)
                    } label: {
                        Label("Export all records as CSV", systemImage: "tablecells")
                    }
                    .disabled(!store.isReady)
                    Button {
                        inlineMessage = nil
                        pendingRestore = nil
                        isImporting = true
                    } label: {
                        Label("Restore JSON backup", systemImage: "square.and.arrow.down")
                    }
                    if store.previousSnapshotAvailable {
                        Button {
                            inlineMessage = nil
                            review(nil)
                        } label: {
                            Label("Recover previous local version", systemImage: "arrow.uturn.backward.circle")
                        }
                    }
                } header: {
                    Text("Data")
                } footer: {
                    if hasChanges {
                        Text("Save settings before opening another ledger screen or using the data tools.")
                    } else {
                        Text("Use JSON to restore a ledger. Choose On My iPhone or iCloud Drive in Files.")
                    }
                }
                .disabled(hasChanges)
                if store.isReady {
                    Section("Ledger time zone") {
                        Text(store.document.ledgerTimeZone.identifier)
                        if store.document.ledgerTimeZone.source == .legacyInferred {
                            Text("This ledger uses the time zone at upgrade or import. The older file had no saved time zone.")
                                .font(.footnote)
                        }
                    }
                }
            }
            .disabled(busy)
            .ledgerList()
            .navigationDestination(for: Destination.self) { destination in
                ledgerDestination(destination)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseEditorButton(title: "Done", hasChanges: hasChanges).disabled(busy)
                }
            }
            .fileExporter(isPresented: $isExporting,
                          document: exportFile,
                          contentType: exportKind.contentType,
                          defaultFilename: exportKind.filename(for: LedgerDay(containing: Date(), calendar: store.document.calendar))) { result in
                Task { @MainActor in
                    switch result {
                    case .success: inlineMessage = "Export saved to Files."
                    case .failure(let error): issue = "Export failed: \(error.localizedDescription)"
                    }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                Task { @MainActor in await receiveImport(result) }
            }
            .confirmationDialog("Replace all current records and settings?", isPresented: $confirmRestore,
                                titleVisibility: .visible, presenting: pendingRestore) { preview in
                Button(preview.isRecovery ? "Recover previous version" : "Replace with backup", role: .destructive) {
                    do {
                        try store.restore(preview)
                        reloadFormSettings()
                        inlineMessage = "Ledger restored and read back from local storage."
                    } catch { issue = "Could not verify restore. " + error.localizedDescription }
                    pendingRestore = nil
                }
                Button("Cancel", role: .cancel) { pendingRestore = nil }
            } message: { preview in
                Text(replacementSummary(preview.document))
            }
        }
        .sheet(item: $editor) { $0.view(in: store) }
        .onChange(of: store.revision) { _, _ in
            if !hasChanges { reloadFormSettings() }
        }
        .interactiveDismissDisabled(hasChanges || busy)
        .editorError($issue)
        .environment(\.calendar, store.document.calendar)
        .environment(\.timeZone, store.document.calendar.timeZone)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func ledgerDestination(_ destination: Destination) -> some View {
        if store.isReady {
            switch destination {
            case .history:
                HoursHistoryView(store: store, path: $path,
                                 onAddHours: { editor = .shift($0, nil) },
                                 onEditShift: { editor = .shift($0.start, $0) },
                                 onEditNote: { editor = .note($0) })
            case .finances:
                FinancialLedgerView(document: store.document, onEdit: { editor = .transaction($0) })
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { editor = .transaction(nil) } label: {
                                Label("Add transaction", systemImage: "plus")
                            }
                        }
                    }
            case .summary:
                ReportDetailsView(document: store.document, period: $period, selectedDate: $selectedDate)
            }
        } else {
            ContentUnavailableView("Ledger unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                   description: Text("Return to Settings to recover your ledger."))
        }
    }

    private func replacementSummary(_ incoming: TimesheetDocument) -> String {
        let zone = incoming.ledgerTimeZone
        let counts = "\(incoming.shifts.count) shifts, \(incoming.dailyNotes.count) notes, \(incoming.transactions.count) transactions."
        let source = zone.source == .legacyInferred ? " The time zone was inferred." : ""
        return "\(counts) Ledger zone \(zone.identifier).\(source) This replaces your ledger. Export a backup first."
    }

    private func reloadFormSettings() {
        revision = store.revision
        let settings = store.document.settings
        loadedSettings = settings
        jobName = settings.jobName
        hourlyRate = ViewFormat.rateText(settings.hourlyRateCents)
        weekStartsMonday = settings.weekStartsMonday
        overtimeAfter40Hours = settings.overtimeAfter40Hours
    }

    private func saveSettings() {
        guard let cents = ViewFormat.parseCents(hourlyRate) else {
            issue = "Enter a valid rate with at most two decimal places."
            return
        }
        do {
            var settings = loadedSettings
            settings.jobName = jobName.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.hourlyRateCents = cents
            settings.weekStartsMonday = weekStartsMonday
            settings.overtimeAfter40Hours = overtimeAfter40Hours
            try store.saveSettings(settings, replacing: loadedSettings, revision: revision)
            reloadFormSettings()
            inlineMessage = "Job settings saved locally."
        } catch { issue = error.localizedDescription }
    }

    private func prepareExport(_ kind: ExportKind) {
        guard !busy else { return }
        inlineMessage = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let data: Data
                switch kind {
                case .json: data = try await store.backupData()
                case .csv: data = try await store.allRecordsCSV()
                }
                exportKind = kind
                exportFile = LedgerExportFile(contents: data)
                isExporting = true
            } catch { issue = "Cannot export. " + error.localizedDescription }
        }
    }

    private func receiveImport(_ result: Result<URL, Error>) async {
        busy = true
        defer { busy = false }
        do {
            let url = try result.get()
            let incoming = try await Task.detached { try BackupReader.read(url) }.value
            review(incoming)
        } catch { issue = "Cannot read backup. " + error.localizedDescription }
    }

    private func review(_ incoming: TimesheetDocument?) {
        do {
            pendingRestore = try store.previewReplacement(backup: incoming)
            confirmRestore = true
        } catch {
            pendingRestore = nil
            issue = "Cannot replace the ledger. " + error.localizedDescription
        }
    }
}
