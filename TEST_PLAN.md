# SplitHours local Mac and iPhone acceptance

Use synthetic records and disposable backups. Apple SDK compilation, signing, and iPhone behavior require local verification.

## Build and install

1. Check out the Phase 4 development branch on a Mac and open SplitHours.xcodeproj in an Xcode version that supports the iPhone's iOS version.
2. Select the SplitHours scheme and run the unsigned build below. Select a development signing team and the paired physical iPhone in Xcode. Use a disposable development bundle identifier if the phone already has a ledger.
3. Build and run on the physical iPhone. Enable Developer Mode if prompted.

```sh
xcodebuild -list -project SplitHours.xcodeproj
xcodebuild -project SplitHours.xcodeproj -scheme SplitHours -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Navigation and entry

- [ ] Confirm the three tabs are **Overview**, **Hours**, and **Payments & Expenses**. Check each tab, the gear, the period controls, and both Overview quick actions with VoiceOver and large Dynamic Type on a small iPhone.
- [ ] Set the default to $15 in Settings with overtime off. In **Hours**, use the calendar button to open Nov 9, 2026. Add 09:00–12:00 and tap **Save & Add Another**. Enter 14:00–17:00 and tap **Save**. Confirm the history and day view each show two intervals and 6 hours, and **Overview** shows $90 in the corresponding week and month.
- [ ] Edit the first shift to end at 13:00. Confirm 7 hours and $105, then restore the original end time. Try an overlapping interval and a reversed interval. Both must be rejected. Try a break outside a shift and overlapping breaks. Both must be rejected.
- [ ] Use **Open day** on a date with no records and add a daily note. Confirm it appears in Hours. Add and delete the only shift on that date. Force-close and reopen the app, then edit and delete the note. Confirm the day remains while the note exists and disappears when both the note and shifts are gone.
- [ ] Enter Nov 10 at 22:00 through 02:00 using **Move end to next day**, then add a timed break from 23:45–00:15. Confirm 1h 45m on each date and 3h 30m combined. Confirm both continuation labels are announced and each day opens the same original shift.

## Payments, expenses, and totals

- [ ] Use a disposable ledger containing only the two shifts from the $90 work example. Add $10 additional compensation using the Overview quick action. Use the finance tab to add a $15 reimbursable expense, a $7 non-reimbursable expense, and a $40 payment. Confirm the all-time outstanding balance is $75, with $7 shown separately. The work total and wages should stay at 6 hours and $90.
- [ ] Edit the payment to $50 and confirm a $65 all-time balance. Delete the payment, then add one for $125. Confirm the all-time balance is −$10.
- [ ] Navigate to an empty week or month. Confirm the period balance shows zero and the all-time outstanding balance remains −$10. Select **All time** and verify the amounts against the finance ledger.
- [ ] In a fresh ledger at $15.30 per hour, add two one-minute shifts on separate days. Confirm each day estimates $0.26 and **All time** estimates $0.51. In a separate ledger with overtime on, confirm six eight-hour shifts in one workweek at $12 per hour total $624.

## Dates and historical rates

- [ ] With the ledger created in America/Chicago, log Nov 7, 2026 at 22:00 through Nov 8 at 02:00, and save a Nov 7 note. Change the device zone to Asia/Tokyo, restart, and verify the note, day and Sunday-start week splits, displayed shift times, and CSV timestamps stay in Chicago time.
- [ ] In a Chicago ledger, enter Mar 8, 2026 01:30 through 03:30 and verify one elapsed hour. Try the overnight shortcut from Mar 7 with an end clock of 02:30. It should ask for a valid end time. On Nov 1 select both occurrences of 01:30 in one shift and verify one elapsed hour and distinct offsets in CSV.
- [ ] In a fresh ledger, record an hour at a $15 default, change the default to $20, and record a second hour. Confirm the two shifts contribute $35. Edit the first shift's note and verify the total. Enable **Set historical rate** on that shift, enter $18, and verify the two shifts contribute $38. Confirm the CSV shows both rates.
- [ ] Switch the workweek start in Settings and confirm the weekly grouping changes as expected. Verify existing shift rates are preserved.

## Offline data, Files, and recovery

- [ ] In Airplane Mode with Wi-Fi off, add, edit, and delete test records. Force-close and reopen the app and verify the expected data. Where Files exposes the app folder, confirm the working and previous-version files are present.
- [ ] While Overview is on an empty past week, choose **Settings → Export all records as CSV**. Save to On My iPhone. Confirm it contains shifts from other weeks, timed breaks, daily notes, and all transaction categories. Verify the balance and totals against **All time**, then check that the same export action opens Files for optional iCloud Drive storage.
- [ ] Choose **Export JSON backup** and save to Files. Change records, start a restore and cancel it, then restore the original backup with confirmation. Verify saved rates, ledger zone, all records, and totals. Check **Recover previous local version** with disposable data.
- [ ] Attempt to restore corrupted JSON. Confirm the app reports the error and existing records stay available.
- [ ] Import disposable schema 1 and 2 backups and a legacy web backup. Verify original records, notes, inferred zone, and legacy wage estimates. For Native v0.2, verify each positive advance becomes one editable payment and untimed overnight breaks show uncertainty. Export and restore schema 3 to verify rates and provenance persist.
