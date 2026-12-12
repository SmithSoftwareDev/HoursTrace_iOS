# SplitHours Native

SplitHours is an offline SwiftUI work ledger for iPhone. Phase 4 is a development candidate. Xcode compilation, signing, and physical iPhone acceptance are required before using it for paid work.

## Work ledger

- **Overview** shows week, month, and all-time hours and financial totals. Use **Add hours** or **Add transaction** from the same screen. The all-time outstanding balance stays visible while you browse a period.
- **Hours** lists days from newest to oldest with work intervals, daily hours, and notes. Tap a day to edit its shifts or note. Use the calendar button to open a date with no entries yet. A note stays in Hours after the last shift on its date is deleted.
- **Payments & Expenses** lists dated transactions. Use **+** to add a payment, additional compensation, reimbursable expense, or non-reimbursable expense. Tap an entry to edit or delete it.

To enter work, tap **Add hours**, set the start and end, and add an unpaid break with its own times if needed. The form shows the applied hourly rate and accepts an optional shift note. For overnight work, select the following date or use **Move end to next day** when offered. **Save & Add Another** keeps the editor open for another interval. Historical rates can be deliberately changed from an existing shift.

Open the gear in **Overview** for the default rate, workweek settings, the ledger time zone, and the data tools. **Export JSON backup** saves a restorable copy. **Export all records as CSV** saves every shift, break, note, and transaction regardless of the selected Overview period.

## Install and build on your macOS Sequoia MacBook

**Required:** A compatible Xcode install. Apple lists **Xcode 26.3** as supporting macOS Sequoia **15.6 or later** and iOS 26.2 device support. Your iPhone's installed iOS release must be compatible with the available Xcode; confirm `xcodebuild -version` and your iPhone version. No Xcode tools are available in the Linux build environment used to generate this project.

1. Check out the development candidate locally on the Mac.
2. Open `SplitHours.xcodeproj` in Xcode.
3. Select the blue **SplitHours project** → **SplitHours target** → **Signing & Capabilities**. Choose your Apple Account's development team. Change the sample bundle identifier `org.example.SplitHoursNative` to a unique identifier you control.
4. Plug your iPhone into the Mac and **Trust** it when asked. If prompted, enable **Developer Mode** in iOS Settings → Privacy & Security, then reboot and confirm.
5. Select your physical iPhone (not a simulator) as the run destination.
6. In Xcode, use **Product → Build** (⌘B), then **Product → Run** (⌘R).
7. Record any compile/signing errors exactly. A real build and device run are the remaining verification gates.

With a free Apple Personal Team, provisioning profiles expire after seven days and the app will periodically need to be rebuilt or reprovisioned. Export a JSON backup before uninstalling or changing the bundle identifier; uninstalling can erase the local app container.

### If Xcode fails

From a Mac Terminal in the extracted project folder:

```sh
xcodebuild -version
xcodebuild -list -project SplitHours.xcodeproj
xcodebuild -project SplitHours.xcodeproj -scheme SplitHours -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

The last command performs an unsigned generic iOS build, **not** an app installation. Running on your iPhone requires signing. Build settings may need updates for your local Mac and selected Xcode version.

### Local portable tests

With Swift 5.9+ installed on macOS or Debian:

```sh
swift test
```

The portable suite covers calculations, migration, CSV and JSON, and disk recovery. [Physical iPhone acceptance tests](TEST_PLAN.md) cover the Apple-specific workflows.

## Where records are stored

The authoritative working file is automatically saved under the **app's local Documents directory** as `timesheet.json`. The file stays on the iPhone without requiring iCloud. A `previous-timesheet.json` snapshot is written before successful changes, as a limited recovery option. Both files are unencrypted, human-readable JSON.

`UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are configured to make the Documents directory visible in Files, where supported. Never edit `timesheet.json` in Files while SplitHours is running: the app rejects unexpected external modifications to prevent overwriting your edits.

Use **Settings → Export JSON backup** to save a separate copy to Files. Select iCloud Drive in Files to place a manual backup there. Select On My iPhone to keep the copy on the device.

**Important:** Back up frequently and before app deletion/reinstallation. A single local app container is not a substitute for a separate backup.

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
- `Sources/App` — SwiftUI tabs, record editors, settings, backup documents, and app startup.
- `SplitHours/Assets.xcassets` — local app icon, no network assets.
- `SplitHours.xcodeproj` — Xcode iPhone app project.
- `Package.swift` and `Tests` — portable Swift tests runnable without Xcode.
- `TEST_PLAN.md` — required iPhone acceptance procedure.

## Privacy

The app source contains no URLSession, networking, WebView, analytics SDKs, advertising ID use, accounts, or telemetry. The privacy manifest declares no tracking or collection by the app. Apple's own installation, signing, and optional iCloud Drive operations are outside the application's code and may involve network services.

MIT-licensed original code and assets.

## Repository development

The portable Foundation package is tested with Swift 6.0 using `swift test`. GitHub Actions runs this suite on ubuntu-24.04 in the Swift 6.0 Jammy container. See [architecture and development](docs/ARCHITECTURE.md) and [agent instructions](AGENTS.md). Apple builds and iPhone tests are performed locally by the developer. Never commit personal records, backups, or signing credentials.
