# SplitHours Native — SwiftUI iPhone App (v0.2)

**Status: source-code candidate. Foundation logic tests pass; actual iOS build, signing, interface, and device storage need Xcode verification.** Do not rely on it for real paid work until the device acceptance test has passed.

A small, original, entirely native SwiftUI application for **manually entered work hours**. No timers, websites, accounts, subscription, analytics, external dependencies, or application-generated network requests.

## v0.2 update (December 2026)

An original, calendar-oriented interface inspired by the feature set of HourKeep / Timesheet: Overtime Calculator (App Store ID 6814655650). Its listing was reviewed; its individual screenshot assets were not accessible. No proprietary source, assets, branding, or exact UI reproduction is included.

- Three native tabs: **Timesheet**, **Calendar**, **Reports**. Settings and backups remain accessible through the gear button.
- Compact weekly list, visible individual intervals, daily totals, and date-specific add controls.
- Month calendar displays hours on each day. Select a date to inspect, add, or edit its shifts.
- Reports cover day, week, two-week cycle, and month. All saved history is accessible; there is no 30-day restriction.
- Set a known two-week pay-period anchor in Settings. The anchor aligns to the selected Sunday/Monday workweek start. Until configured, the app uses an illustrative fixed cycle beginning the week of January 4, 2026.
- Reports use the existing weekly 40-hour overtime option; when a report begins midweek, earlier work in that week still counts toward the threshold. Report pay rounds once. CSV row estimates reconcile to the report's rounded total.
- Export rectangular, spreadsheet-compatible CSV with dates, times, unpaid breaks, regular/overtime minutes, rate, estimated gross pay, payments, balance, notes, and total row. User-entered job names and notes are formula-injection guarded. Files export uses the system picker.
- Save & add another shift keeps the editor open on the same day. A suggested adjacent start time can be changed manually. No timer, background activity, subscriptions, or paywall.
- Original JSON working-file format remains schemaVersion 1 with an optional payPeriodAnchor field. Native v0.1 backups and legacy web v1 backups remain supported. Opening v0.2 data with an older app may discard the optional anchor if rewritten; retain a backup before downgrading.
- Scope: one job, one current USD rate, optional weekly overtime. Multiple jobs, PDF, daily overtime rules, rounding policies, widgets, and reminders are not added in v0.2. Earlier payment-advance functionality is retained.

## Included

- Unlimited separate work periods per day (within a 50,000-record validation cap).
- Work date/start/end using system date/time pickers; overnight shifts with the next day's end date.
- Unpaid break (minutes), notes, and optional payment already received.
- Automatic per-shift, per-day, and per-week worked-hour totals.
- Adjustable job name, USD hourly rate, workweek start (Sunday/Monday), and optional 1.5× weekly overtime after 40 hours.
- Estimated weekly earned, received, and outstanding amounts. The estimator is **not a payroll engine**.
- Offline JSON auto-save to a single file, `timesheet.json`, in the app's Documents directory, with atomic writes and a previous-good local snapshot.
- Files app access to the working JSON where iOS exposes the app's Documents folder: `On My iPhone → SplitHours`.
- Explicit JSON backup via the native Files picker (On My iPhone or user-selected iCloud Drive), and full restore with confirmation.
- Import of original SplitHours offline web-app v1 JSON backups. Old test-only Shortcuts JSON records are not accepted as whole-timesheet backups.
- Dark charcoal/slate appearance with muted teal accents; built-in iOS date and time controls.
- Minimum iOS 17; iPhone-only target. No third-party packages.

## Install and build on your macOS Sequoia MacBook

**Required:** A compatible Xcode install. Apple lists **Xcode 26.3** as supporting macOS Sequoia **15.6 or later** and iOS 26.2 device support. Your iPhone's installed iOS release must be compatible with the available Xcode; confirm `xcodebuild -version` and your iPhone version. No Xcode tools are available in the Linux build environment used to generate this project.

1. Download and unzip `SplitHours-Native-v0.2.zip` locally on the Mac (not inside the ZIP preview).
2. Open `SplitHours-Native-v0.2/SplitHours.xcodeproj` in Xcode.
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

The 48 Foundation tests pass under Swift 6.2.1 on Linux, covering arithmetic, overnight/DST, legacy JSON import, overlap, atomic persistence, recovery, and record totals beyond 1,000, report ranges, anchored two-week cycles, cross-period weekly overtime, and CSV escaping/reconciliation. This does **not** prove the SwiftUI target compiles or runs on Apple devices.

## Where the hours are stored

The authoritative working file is automatically saved under the **app's local Documents directory** as `timesheet.json`. The file stays on the iPhone without requiring iCloud. A `previous-timesheet.json` snapshot is written before successful changes, as a limited recovery option. Both files are unencrypted, human-readable JSON.

`UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are configured to make the Documents directory visible in Files, where supported. Never edit `timesheet.json` in Files while SplitHours is running: the app rejects unexpected external modifications to prevent overwriting your edits.

Use **Settings & Backup → Export JSON backup** to save a separate copy to Files. Selecting `iCloud Drive` allows Apple's system services to sync that copy. This is **manual**, not automatic iCloud backup. Selecting `On My iPhone` avoids iCloud entirely. No backup is automatically sent to a server.

**Important:** Back up frequently and before app deletion/reinstallation. A single local app container is not a substitute for a separate backup.

## Calculation rules

- A shift's elapsed time is the absolute difference between start and end (supports overnight and DST). Unpaid minutes are deducted.
- Each session must last 1 minute through 24 hours, have an unpaid break shorter than the elapsed session, and must not overlap any other session (adjacent sessions are allowed).
- Weekly, daily, two-week, and monthly totals attribute a shift **entirely to its starting local date**. Employers may split overnight/week-boundary hours differently. Calendar grouping follows the device calendar/time zone; changing zones can move a shift to another local date. Changing job settings recalculates historical estimates; per-shift rate/rule snapshots are not implemented.
- Money is stored as integer cents. Each report calculates pay from total regular/overtime **minutes**, rounding once to the nearest cent. In CSV, per-shift cent allocations reconcile with the report total; the final totals row is not an additional shift. Separate reports can differ by a cent if independently rounded.
- When overtime is enabled, 1.5× applies only after 40 hours per selected workweek. Holidays, taxes, double time, variable rates, paid breaks, and employer-specific rules are not modeled.
- Received amounts are tracked separately and do not reduce worked hours or earned pay.
- Invalid or unreadable backups are rejected. A damaged working file blocks editing instead of silently resetting to zero.

## Project layout

- `Sources/Core` — pure Foundation models, validation, week calculations, legacy importer, and disk persistence.
- `Sources/App` — SwiftUI home dashboard, session editor, settings, backup file document, and app startup.
- `SplitHours/Assets.xcassets` — local app icon, no network assets.
- `SplitHours.xcodeproj` — Xcode iPhone app project.
- `Package.swift` and `Tests` — portable Swift tests runnable without Xcode.
- `TEST_PLAN.md` — required iPhone acceptance procedure.

## Privacy

The app source contains no URLSession, networking, WebView, analytics SDKs, advertising ID use, accounts, or telemetry. The privacy manifest declares no tracking or collection by the app. Apple's own installation, signing, and optional iCloud Drive operations are outside the application's code and may involve network services.

MIT-licensed original code. This project borrows functional requirements but does not copy proprietary code or design assets from Shift & Hours Tracker: Pay Log.

## Repository development

The portable Foundation package is tested with Swift 6.0 using `swift test`. GitHub Actions runs this suite on ubuntu-24.04 in the Swift 6.0 Jammy container. See [architecture and development](docs/ARCHITECTURE.md) and [agent instructions](AGENTS.md). Apple builds and iPhone tests are performed locally by the developer. Never commit personal records, backups, or signing credentials.
