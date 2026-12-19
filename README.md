# HoursTrace

HoursTrace is a free, offline SwiftUI work ledger for iPhone by **Smith Software Development**. This migration candidate builds on the Phase 6 interface. Use only disposable records for acceptance. Xcode compilation, signing, and physical iPhone acceptance are required before using it for paid work.

## Work ledger

- **Home** shows hours worked and estimated wages for the selected week, month, or all time. Use **Add Hours** for manual shift entry. The small plus button in the lower-right corner adds a transaction.
- **Settings → Hours history** lists work intervals, daily totals, and notes. Tap a day to edit its shifts or note. Use the calendar button to open a date with no entries. A note stays in the history after the last shift on its date is deleted.
- **Settings → Payments & expenses** lists dated transactions. Use **+** to add a payment, additional compensation, reimbursable expense, or non-reimbursable expense. Tap an entry to edit or delete it.
- **Settings → Summary details** shows the full financial breakdown, including the all-time outstanding balance. Home and Summary details share their period selection.

To enter work, tap **Add hours**, set the start and end, and add an unpaid break with its own times if needed. The form shows the applied hourly rate and accepts an optional shift note. For overnight work, select the following date or use **Move end to next day** when offered. **Save & Add Another** saves once and opens another interval with no duration. Set its end before saving. Cancel discards only the open draft after confirmation. Historical rates can be deliberately changed from an existing shift.

Open the gear on **Home** for the default rate, workweek settings, the ledger time zone, and the data tools. **Export JSON backup** saves a restorable copy. **Export all records as CSV** saves every shift, break, note, and transaction regardless of the selected period.

## Local acceptance on Mac and iPhone

Follow the [checkout, build, signing and physical iPhone checklist](TEST_PLAN.md). Use the exact reviewed commit and a separate test bundle ID. The project targets iPhone on iOS 17 or later. Its source and SDK minimum is Xcode 15.0 with Swift 5.9 on macOS Ventura 13.5. Choose a compatible newer Xcode on Sequoia. Check the installed iOS version and Xcode’s device support separately.

Run `swift test` for portable calculations, storage, the editor save paths and formatting. The Linux suite excludes the Apple UI, file provider and device protection code. [Phase 5 audit and limits](docs/PHASE_5_AUDIT.md)

## Where records are stored

The working file remains in the app’s local Documents directory as `timesheet.json`. A successful change normally keeps one previous version in `previous-timesheet.json`. Recovery replaces the whole ledger. A later save can rotate the only recovery copy. Verify a restore by reopening and checking the actual records and totals.

**Before installing over an existing ledger**, save a separate JSON backup outside the app container and verify it by restoring into an isolated test installation and comparing records and totals. Move any exports saved inside the old SplitHours folder to a separate location. An in-place upgrade requires compatible signing and the same effective app identity. A matching display name or project bundle ID alone cannot establish this. Phase 5 turns off public Documents sharing so Files cannot directly edit or delete the active ledger. The app requests iOS Complete Protection for its internal files. Use a device passcode. The files contain readable JSON once accessible. System backups, memory, screenshots and exported copies have separate protections.

Use **Settings → Export JSON backup** for a complete copy in Files. Choose a separate folder under On My iPhone or choose iCloud Drive manually. CSV is for review. HoursTrace does not password-protect either export. Keep an independent, verified backup before deleting the app, changing bundle ID or restoring. Removing the app can erase its container.

## Calculation rules

- Shifts must generally be 1 minute through 24 hours, measured to the nearest minute. Adjacent shifts are allowed. Unpaid breaks must fall within the shift and cannot overlap.
- Calendar reports split elapsed work and timed breaks at local midnight. One Friday 10 PM–Saturday 2 AM shift contributes two hours to each day. The same allocation carries through workweek, month, and year boundaries and uses actual elapsed time on daylight-saving days.
- The ledger saves its IANA time zone at creation or legacy upgrade. It uses that zone for entry, calendar boundaries, reports, and exports. Travel leaves historical allocations in the saved zone. Daily notes and financial transactions keep their recorded civil dates.
- Each shift saves the rate applicable when it is recorded. The default rate applies to new entries. Existing shifts can be repriced by explicitly setting a historical rate in the shift editor. Weekly overtime uses the rate saved on each affected shift. Each report rounds wages once. Use the **All time** balance for the authoritative balance.
- Outstanding balance is wages plus additional compensation and reimbursable expenses, minus received payments. Non-reimbursable expenses are shown separately. A negative balance records an overpayment.

## Upgrading from Native v0.2

Version 1 backups remain readable. Shift notes are preserved as shift annotations. Each positive shift advance becomes one independent payment, dated to the shift's start day in the import time zone because the original file did not store a payment date. Review those dates in the financial ledger.

Legacy breaks retain their recorded duration. When a break's placement between days is unknown, a partial report shows worked time as an upper bound. A report containing the complete shift deducts the full break. Edit the shift and enter timed breaks to resolve daily allocation and any pending overtime.

First open upgrades schema 1 or 2 to schema 3 and preserves any existing recovery snapshot. The upgrade uses the device zone and marks the old saved default as a legacy estimate for each shift. A schema 3 backup retains those assumptions, recorded rates, and every ledger record. Export a separate JSON backup before upgrading or downgrading. [Schema, migration, and export details](docs/ARCHITECTURE.md)

## Project layout

- `Sources/Core` — Foundation models, calendar and financial calculations, CSV export, migrations, and disk persistence.
- `Sources/App` — SwiftUI home, record editors, settings, backup documents, and app startup.
- `SplitHours/Assets.xcassets` — local app icon, no network assets.
- `SplitHours.xcodeproj` — Xcode iPhone app project.
- `Package.swift` and `Tests` — portable Swift tests runnable without Xcode.
- `TEST_PLAN.md` — required iPhone acceptance procedure.

## Privacy

The app source contains no URLSession, networking, WebView, analytics SDKs, advertising ID use, accounts, or telemetry. The privacy manifest declares no tracking or collection by the app. Apple's own installation, signing, and optional iCloud Drive operations are outside the application's code and may involve network services.

## License

HoursTrace is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`). Earlier SplitHours MIT grants remain valid. Keep the [original MIT notice](NOTICES/MIT-SplitHours.txt) with the applicable material. See [scope, owner-provided provenance and distribution obligations](docs/LICENSE_REVIEW.md).

## Repository development

The canonical repository is [SmithSoftwareDev/HoursTrace_iOS](https://github.com/SmithSoftwareDev/HoursTrace_iOS). See the [migration notes](docs/MIGRATION.md) for the source baseline, retained build names and unsigned build plan.

The portable Foundation package is tested with Swift 6.0 using `swift test`. GitHub Actions runs this suite on ubuntu-24.04 in the Swift 6.0 Jammy container. See [architecture and development](docs/ARCHITECTURE.md) and [agent instructions](AGENTS.md). A separate development workflow may build unsigned iPhone packages with owner approval. Signing and physical iPhone tests remain local. Never commit personal records, backups, or signing credentials.
