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
    @State private var payPeriodAnchor: Date

    @State private var exportFile: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingRestore: TimesheetDocument?
    @State private var confirmRestore = false
    @State private var confirmRecovery = false
    @State private var inlineMessage: String?

    init(store: TimesheetStore) {
        self.store = store
        _loadedSettings = State(initialValue: store.document.settings)
        _jobName = State(initialValue: store.document.settings.jobName)
        _hourlyRate = State(initialValue: ViewFormat.rateText(store.document.settings.hourlyRateCents))
        _weekStartsMonday = State(initialValue: store.document.settings.weekStartsMonday)
        _overtimeAfter40Hours = State(initialValue: store.document.settings.overtimeAfter40Hours)
        _payPeriodAnchor = State(initialValue: store.document.settings.payPeriodAnchor ?? store.document.calendar.date(from: DateComponents(year: 2026, month: 1, day: 4)) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Job")
                        Spacer()
                        TextField("My Job", text: $jobName)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 190)
                    }
                    HStack {
                        Text("Default hourly rate")
                        Spacer()
                        Text("$").foregroundStyle(Theme.secondary)
                        TextField("0.00", text: $hourlyRate)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 115)
                    }
                    Toggle("Week starts Monday", isOn: $weekStartsMonday)
                    Toggle("Estimate overtime after 40 hours", isOn: $overtimeAfter40Hours)
                    DatePicker("Two-week cycle anchor", selection: $payPeriodAnchor, displayedComponents: .date)
                } header: {
                    Text("Job and pay")
                } footer: {
                    Text("The default rate applies to new shifts. Changing overtime or the workweek start can recalculate historical overtime. The two-week anchor aligns to your selected workweek start.")
                }
                Section {
                    Button("Save job settings") { saveSettings() }
                        .fontWeight(.bold)
                        .disabled(!store.isReady)
                }
                Section {
                    Button {
                        prepareExport()
                    } label: {
                        Label("Export JSON backup", systemImage: "square.and.arrow.up")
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
                    Text("Backups")
                } footer: {
                    Text("Choose On My iPhone for an entirely local backup, or iCloud Drive for an optional Apple-managed backup. Restoring replaces the current timesheet after confirmation.")
                }
                Section("Ledger time zone") {
                    Text(store.document.ledgerTimeZone.identifier)
                    if store.document.ledgerTimeZone.source == .legacyInferred {
                        Text("This ledger uses the time zone at upgrade or import. The older file had no saved time zone.")
                            .font(.footnote)
                    }
                }
                Section("Local storage") {
                    Label("No server, accounts, analytics, or tracking", systemImage: "lock.shield")
                    Text("Working data: On My iPhone → SplitHours → timesheet.json")
                    Text("The app also keeps a previous-timesheet.json snapshot before changes. Do not edit the working file while SplitHours is open.")
                }
                .font(.footnote)
                if let inlineMessage {
                    Section("Status") {
                        Text(inlineMessage)
                            .foregroundStyle(inlineMessage.contains("saved") || inlineMessage.contains("export") ? Theme.accent : .red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings & Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(isPresented: $isExporting,
                          document: exportFile,
                          contentType: .json,
                          defaultFilename: "SplitHours-backup-\(LedgerDay(containing: Date(), calendar: store.document.calendar).isoDate)") { result in
                switch result {
                case .success: inlineMessage = "Backup exported. Check the selected Files folder."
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
        payPeriodAnchor = settings.payPeriodAnchor ?? store.document.calendar.date(from: DateComponents(year: 2026, month: 1, day: 4)) ?? Date()
    }

    private func saveSettings() {
        guard let cents = ViewFormat.parseCents(hourlyRate) else {
            inlineMessage = "Enter a valid rate with at most two decimal places."
            return
        }
        do {
            let calendar = store.document.calendar
            let fallbackAnchor = calendar.date(from: DateComponents(year: 2026, month: 1, day: 4))
            let originalPickerDate = loadedSettings.payPeriodAnchor ?? fallbackAnchor
            let anchor = originalPickerDate == payPeriodAnchor
                ? loadedSettings.payPeriodAnchor : calendar.startOfDay(for: payPeriodAnchor)
            let settings = JobSettings(jobName: jobName.trimmingCharacters(in: .whitespacesAndNewlines),
                                       hourlyRateCents: cents,
                                       weekStartsMonday: weekStartsMonday,
                                       overtimeAfter40Hours: overtimeAfter40Hours,
                                       payPeriodAnchor: anchor)
            try store.saveSettings(settings, replacing: loadedSettings)
            loadedSettings = settings
            inlineMessage = "Job settings saved locally."
        } catch { inlineMessage = error.localizedDescription }
    }

    private func prepareExport() {
        do {
            exportFile = BackupFile(contents: try store.backupData())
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
