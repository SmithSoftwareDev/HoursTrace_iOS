# SplitHours Phase 1 — Physical iPhone acceptance test

**Do not enter actual work records before completing P0 tests.** Device and Xcode execution have not been verified during source generation.

## P0: Installation and integrity

- [ ] Xcode can open `SplitHours.xcodeproj`, list `SplitHours` scheme, and build for iPhone.
- [ ] App installs, launches, and displays a dark weekly dashboard; no crashes.
- [ ] Settings → set hourly rate to **$15.00**, save, leave and reopen settings; rate persists.
- [ ] Enable Airplane Mode and turn Wi-Fi off. Reopen app and confirm editing works without network.
- [ ] Add **Nov 9, 2026, 9:00 AM–12:00 PM**, with no unpaid break → **3h 00m**.
- [ ] Add **Nov 9, 2026, 2:00 PM–5:00 PM**, with no unpaid break → **6h 00m / $90.00** for week.
- [ ] Both sessions appear as separate, editable entries under that date.
- [ ] Force-close app, reopen while offline, and confirm both sessions and $90 remain.
- [ ] Files → On My iPhone → SplitHours → `timesheet.json` exists and contains both entries (if folder visibility is available).
- [ ] Export JSON backup to **On My iPhone** and confirm its contents are nonempty/readable.
- [ ] Edit first session to end at 1:00 PM; expected **7h 00m / $105.00**.
- [ ] Restore original backup; confirm **6h 00m / $90.00** after confirmation.
- [ ] Delete one test session; confirm **3h 00m / $45.00**, then restore original again.

## P0: Validation, failed saves and recovery

- [ ] Try an end earlier than start on the same date → refused; no record saved.
- [ ] Try two overlapping sessions → refused; existing data remains intact.
- [ ] Try an unpaid break outside the shift, then try overlapping breaks. Both saves are refused.
- [ ] Export backup, then choose an invalid or corrupted JSON file → error; no existing records replaced.
- [ ] In Files, make a safe copy of the working file; avoid changing it during ordinary use.
- [ ] Verify the previous-snapshot recovery action is offered after multiple successful saves.

## P1: Date and pay edge cases

- [ ] Enter Nov 10, 10 PM through Nov 11, 2 AM with a break from 11:45 PM to 12:15 AM. Verify 1h 45m on each date and 3h 30m combined. Tap either day’s shift to edit the same record.
- [ ] Week navigation Sunday/Monday changes grouping appropriately.
- [ ] Overtime on: six 8-hour sessions at $12/hour → 48 hours, $624 gross.
- [ ] In Reports, record a payment in Financial ledger. Confirm it changes the outstanding balance and leaves estimated wages and worked hours unchanged.
- [ ] Large Dynamic Type; VoiceOver; smaller iPhone screen; date/time picker usability.
- [ ] Import an old **SplitHours PWA JSON backup** containing split shifts; new native JSON is then exportable.
- [ ] Restart iPhone and confirm data remains.

## Known limitations

- Native iOS compilation and device installation remain unverified until the above runs.
- iCloud Drive backups are manual. iCloud syncing necessarily uses Apple networking; normal app code has no network calls.
- Free Personal Team signing expires periodically, so back up before reinstalls.
- Payroll estimates do not reproduce every employer's overtime/week-boundary rules.
- Local working JSON may be editable through Files; never edit it externally while the app is open.
- UI has not undergone an independent Sol model audit or physical-device accessibility audit.

## Bug report template

```text
Mac: [model, RAM, macOS Sequoia version]
Xcode: [xcodebuild -version]
iPhone/iOS: [device and version]
Step: [which checklist step]
Expected: [...]
Actual: [...]
Error or screenshot: [...]
``` 

## Additional report and export checks

- [ ] Verify all three native tabs on a physical iPhone, using the existing dark theme, including large text and VoiceOver.
- [ ] In Timesheet, add a first shift (9 AM–noon) then tap Save & add another; enter 2–5 PM on the same date. At $15/hour, confirm 6h / $90 and two distinct records. Close/reopen.
- [ ] Select that date in Calendar; confirm its 6h indication and both shifts. Navigate past months and return to today. Edit a past record and verify calendar and report totals change.
- [ ] Compare Day, Week, 2 weeks, Month, and All reports using a known anchor. Confirm entries before/after the report are included only in their correct periods. For optional weekly overtime, verify earlier work in a week affects later day/month reports, and a new week resets the threshold.
- [ ] Export All as CSV to On My iPhone in Airplane Mode. Inspect shift IDs and allocations, timed-break rows, note rows, financial categories, dates, and totals. Compare with the report. Exclude the totals row when summing spreadsheet entries.
- [ ] Export a JSON backup, restore it in a disposable installation/test database, and verify shifts, breaks, notes, transactions, rate, and pay-period anchor. Check previous-version recovery. Verify old v0.1 backups still import without an anchor.
- [ ] With iCloud Drive optional, confirm selecting a local Files destination does not require the cloud. Only Apple-managed iCloud backups may use Apple network services.
- [ ] After device tests pass, audit any data-integrity defects before depending on the app for real wages.


## Phase 1 data acceptance

- [ ] Create a daily note on a date with no shifts. Add and delete a shift, restart the app, then edit the note and confirm it persists independently. Verify the date’s indicator in Calendar.
- [ ] Add both expense categories, additional compensation, and a received payment that exceeds the amount owed. Confirm the negative balance and that personal expenses are shown separately. Change a category and date, then delete the transaction.
- [ ] Import a disposable Native v0.2 backup with a shift advance and an overnight duration-only break. Confirm the payment appears exactly once, the original shift annotation survives, and the advance date is editable. Check the partial report’s pending-break message. Enter the actual break times to resolve it.
- [ ] On a disposable installation, open a schema 1 working file, save a change, and confirm recovery restores the previous schema 1 contents. Export and restore the migrated schema 2 records using Files on the device. Repeat with an optional iCloud Drive location.
- [ ] While using a time zone with a fall-back transition, enter a shift starting and ending at the two occurrences of the same local clock time. Use the occurrence controls and verify the actual elapsed time. Inspect VoiceOver labels and the controls at large text sizes.
