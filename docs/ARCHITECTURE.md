# SplitHours architecture

The SwiftUI app and its store live in `Sources/App`. The portable package covers `Sources/Core`, the store and Foundation formatting. Apple observation and SwiftUI are conditionally compiled. There are no external dependencies. Run `swift test` with Swift 6.0 on Linux. GitHub Actions uses the Swift 6.0 Jammy container on ubuntu-24.04. Xcode, signing, and physical iPhone verification are local. [Device acceptance tests](../TEST_PLAN.md)

## Work allocation

Each shift has one UUID and absolute start and end instants. Timed unpaid breaks have their own UUIDs and absolute bounds. A break must fit inside its shift, and shifts and breaks reject overlaps within their respective collections. Adjacent intervals are valid.

Reports derive daily slices using half-open calendar intervals in the saved IANA ledger time zone using the Gregorian calendar. They split at actual midnight boundaries, including clock changes, and measure duration by elapsed time. A slice can reference a shift that began on another date. A workweek report counts the shift UUID once even if the shift has two slices in the week. Sub-minute differences use cumulative nearest-minute rounding so the slices add up to the whole shift.

Some historical rollbacks return briefly to the prior civil date after midnight. The allocator splits at the return and second midnight, and filters by the start of each civil day. The report scans through a second occurrence of its end boundary when necessary. The shift UUID identifies the original entry. Slice start instants distinguish its multiple segments in SwiftUI. Calendar labels can recur, so a single continuous date range is insufficient to reconstruct those segments.

The existing optional weekly overtime estimate uses chronological work in the configured Sunday or Monday workweek. Days and months that start midweek include the earlier work as overtime context. Reports price each slice at its shift’s saved rate, including any overtime on that slice. Wages use integer arithmetic and round to cents once at the end of each report. CSV wage rows use cumulative rounding to reconcile to the displayed total. The **All** report is the authoritative balance. Adding independently rounded period balances can give a different result.

## Schema version 3

- `ledgerTimeZone` stores an IANA identifier and its source. A new ledger captures the device zone at creation. The saved zone governs the entry controls, dates, allocation, and exports. Settings displays the zone as read-only. Notes and transaction dates are stored independently as civil dates.
- `settings` retains job name, default hourly rate in cents, the workweek rule, the optional overtime rule, and the two-week anchor. Changing the default applies to newly entered shifts, including backdated entries.
- `shifts` holds work intervals, timed breaks, optional shift annotations, and `legacyBreakMinutes` for migrated untimed breaks. Each shift saves integer cents and rate provenance as `recorded` or `legacyEstimate`. Editing a saved rate requires selecting **Set historical rate** and entering an amount. Instants use Foundation reference-date seconds since 2001-01-01 00:00:00 UTC, preserving subsecond values.
- `dailyNotes` holds at most one note per Gregorian `YYYY-MM-DD` date. Work hours and finance calculations do not use note contents.
- `transactions` holds a UUID, category, civil date, description, positive integer cents, and optional notes. Imported advances store the original shift UUID as provenance. Edits or deletion of either record are independent.
- Outstanding balance is estimated wages plus additional compensation and reimbursable expenses, minus payments. Personal expenses do not change that balance. Negative balances are retained.

## Migration and ambiguity

Schema 1 and 2 could estimate wages from the saved default and had no ledger time-zone field. Opening or importing a legacy file uses the device zone at that time and marks it as inferred. A legacy local recovery file uses the known ledger zone when available. Existing absolute timestamps and civil dates stay intact. Each migrated shift keeps the old saved default as an estimate with visible provenance. The original hourly rate and time zone at the time of work cannot be recovered from these files.

System zones with whole-hour fixed offsets can use their IANA Etc/GMT equivalent. If the system supplies a fixed offset without a supported IANA equivalent, the ledger uses Etc/UTC and displays that choice in Settings. A schema 3 backup carries its own zone and rates.

Native v0.1 and v0.2 use schema 1 with ISO 8601 instants. The decoder preserves shift UUIDs, times, notes, and job settings. It leaves distinct shift annotations intact even when several shifts occurred on the same day. It does not create a daily note from those annotations.

Each positive `receivedCents` amount becomes one `paymentReceived` transaction with the same UUID in the independent transaction collection. The old payment count and exact cents are preserved. The original data contains no true receipt date. The importer uses the shift’s start day in the import time zone, labels the entry as an imported shift advance, and keeps its provenance so the date can be reviewed and edited. Zero meant there was no payment. Schema 2 introduced independent transactions. Schema 3 carries them forward with their existing dates and provenance.

The original duration-only break stays attached to its shift. It is fully deductible in a report containing the shift, and it is exact for single-day shifts. For an overnight shift, day slices and any report cutting through the shift show time before the unknown deduction and disclose how many unpaid minutes might still apply. An all-records report deducts every untimed break. A report that includes the entire shift within one workweek can classify its net time for overtime. An unresolved cross-week break gives each affected week a range of prior worked minutes. The ambiguous portion is estimated at base rate and flagged when overtime might apply. Later shifts receive all overtime confirmed even by the lower bound. Entering timed breaks resolves those ambiguities.

The web v1 formats remain readable. Web shift IDs are assigned reproducibly by source order. Web times are interpreted in the import time zone, and invalid local times are rejected. A repeated web clock time uses the calendar’s first occurrence because the source did not store an offset. A current app can read old files. Schema 3 requires an updated app.

## Local storage and exports

First open validates and upgrades a legacy working file atomically to pin the migration assumptions before another launch or device-zone change. Existing recovery files stay in place during the upgrade. Import reads at most 72,000,001 bytes to enforce the 72 MB limit. Native fields are checked against the version and containing object before the restore confirmation. Both restore and recovery bind confirmation to the observed primary bytes. Recovery also checks the reviewed snapshot bytes. The store reopens and compares the written bytes and decoded document before reporting success. A failed read-back requires checking the ledger because replacement may already have occurred.

Each editor captures a revision and the original record. A different loaded ledger, a committed change, a repeated insert or an edit with a stale original is rejected. The revision is in memory and adds no schema fields. A successful Save & Add Another starts a fresh draft and revision.

An ordinary save keeps the previous working version in `previous-timesheet.json`. Ordinary writes compare the on-disk bytes with the loaded version and leave the previous snapshot intact on an identical save. A valid primary is copied to a temporary recovery file before the primary is replaced. On restart, a staged copy equal to the primary indicates an interrupted write, so the older snapshot is kept. Otherwise the validated staged copy becomes the previous version. Writes serialize within the process. An explicitly confirmed restore snapshots the current valid file and protects the previous snapshot when the working file is corrupt. The default empty ledger is created only when both files are absent. Unreadable, unsupported, and invalid data is reported to the user.

Import expects UTF-8 JSON with whole-number tokens for cents, minutes, and versions. Duplicate keys, conflicting fields from other formats, invalid legacy timestamps, and repeated advance provenance are rejected before replacement. A transaction and its source shift can share a UUID because they belong to independent collections.

Public Documents sharing is off. Internal writes request iOS Complete Protection, including the staged copy. Existing local files are assigned this class on bootstrap. See the [audit](PHASE_5_AUDIT.md) for limitations. Files export keeps iCloud Drive optional and user-directed. JSON is the complete, lossless restore format. CSV is a rectangular report. Its Shift rows contain an allocation range and the full original bounds and ID. The same shift ID can appear on multiple dates. Timed break, Daily note, and Transaction rows carry their own source fields. Shift rows include their rate and rate source. The Total row identifies whether the balance covers a selected period or all records. Its hourly rate is blank when shift rates differ. In a partial report, inspect the pending break and overtime columns before using the amounts. The **All** report exports all records.
