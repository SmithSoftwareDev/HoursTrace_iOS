import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: TimesheetStore
    @Environment(\.dismiss) private var dismiss

    @State private var loadedSettings: JobSettings
    @State private var jobName: String
    @State private var hourlyRate: String
    @State private var weekStartsMonday: Bool
    @State private var overtimeAfter40Hours: Bool

    @State private var exportFile: LedgerExportFile?
    @State private var exportKind = ExportKind.json
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingRestore: TimesheetDocument?
    @State private var confirmRestore = false
    @State private var confirmRecovery = false
    @State private var inlineMessage: String?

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

    init(store: TimesheetStore) {
        self.store = store
        _loadedSettings = State(initialValue: store.document.settings)
        _jobName = State(initialValue: store.document.settings.jobName)
        _hourlyRate = State(initialValue: ViewFormat.rateText(store.document.settings.hourlyRateCents))
        _weekStartsMonday = State(initialValue: store.document.settings.weekStartsMonday)
        _overtimeAfter40Hours = State(initialValue: store.document.settings.overtimeAfter40Hours)
    }

    var body: some View {
        NavigationStack {
            Form {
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
                        isImporting = true
                    } label: {
                        Label("Restore JSON backup", systemImage: "square.and.arrow.down")
                    }
                    if store.previousSnapshotAvailable {
                        Button {
                            confirmRecovery = true
                        } label: {
                            Label("Recover previous local version", systemImage: "arrow.uturn.backward.circle")
                        }
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Use JSON to restore a ledger. Choose On My iPhone or iCloud Drive in Files.")
                }
                Section("Ledger time zone") {
                    Text(store.document.ledgerTimeZone.identifier)
                    if store.document.ledgerTimeZone.source == .legacyInferred {
                        Text("This ledger uses the time zone at upgrade or import. The older file had no saved time zone.")
                            .font(.footnote)
                    }
                }
                if let inlineMessage {
                    Section("Status") {
                        Text(inlineMessage)
                    }
                }
            }
            .ledgerList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(isPresented: $isExporting,
                          document: exportFile,
                          contentType: exportKind.contentType,
                          defaultFilename: exportKind.filename(for: LedgerDay(containing: Date(), calendar: store.document.calendar))) { result in
                switch result {
                case .success: inlineMessage = "Export saved to Files."
                case .failure(let error): inlineMessage = "Export failed: \(error.localizedDescription)"
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                receiveImport(result)
            }
            .confirmationDialog("Replace all current records and settings?", isPresented: $confirmRestore,
                                titleVisibility: .visible) {
                Button("Replace with backup", role: .destructive) {
                    guard let pendingRestore else { return }
                    do {
                        try store.restore(pendingRestore)
                        reloadFormSettings()
                        inlineMessage = "Backup restored and saved locally."
                    } catch { inlineMessage = "Restore failed: \(error.localizedDescription)" }
                    self.pendingRestore = nil
                }
                Button("Cancel", role: .cancel) { pendingRestore = nil }
            } message: {
                if let pendingRestore {
                    let zone = pendingRestore.ledgerTimeZone
                    Text("This replaces the active records. After restoring, the ledger will use \(zone.identifier).")
                }
            }
            .confirmationDialog("Recover the previous local timesheet?", isPresented: $confirmRecovery) {
                Button("Recover previous version", role: .destructive) {
                    do {
                        try store.recoverPrevious()
                        reloadFormSettings()
                        inlineMessage = "Previous file restored and saved locally."
                    } catch { inlineMessage = "Recovery failed: \(error.localizedDescription)" }
                }
            }
        }
        .environment(\.calendar, store.document.calendar)
        .environment(\.timeZone, store.document.calendar.timeZone)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func reloadFormSettings() {
        let settings = store.document.settings
        loadedSettings = settings
        jobName = settings.jobName
        hourlyRate = ViewFormat.rateText(settings.hourlyRateCents)
        weekStartsMonday = settings.weekStartsMonday
        overtimeAfter40Hours = settings.overtimeAfter40Hours
    }

    private func saveSettings() {
        guard let cents = ViewFormat.parseCents(hourlyRate) else {
            inlineMessage = "Enter a valid rate with at most two decimal places."
            return
        }
        do {
            var settings = loadedSettings
            settings.jobName = jobName.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.hourlyRateCents = cents
            settings.weekStartsMonday = weekStartsMonday
            settings.overtimeAfter40Hours = overtimeAfter40Hours
            try store.saveSettings(settings, replacing: loadedSettings)
            loadedSettings = settings
            inlineMessage = "Job settings saved locally."
        } catch { inlineMessage = error.localizedDescription }
    }

    private func prepareExport(_ kind: ExportKind) {
        do {
            let data: Data
            switch kind {
            case .json: data = try store.backupData()
            case .csv: data = try store.allRecordsCSV()
            }
            exportKind = kind
            exportFile = LedgerExportFile(contents: data)
            isExporting = true
        } catch { inlineMessage = "Cannot export: \(error.localizedDescription)" }
    }

    private func receiveImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let raw = try Data(contentsOf: url)
            let decoded = try JSONCodec.decode(raw)
            pendingRestore = decoded
            confirmRestore = true
        } catch {
            inlineMessage = "Cannot read backup: \(error.localizedDescription)"
        }
    }
}
