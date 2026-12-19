# HoursTrace local Mac and iPhone acceptance

Use only disposable data in a fresh test install. Keep existing ledgers and verified backups separate. Record the exact Git commit, Mac model, macOS, Xcode, iPhone model and iOS versions.

## Choose Xcode

Check **About This Mac** and **iPhone → Settings → General → About**. The source and SDK floor is Xcode 15.0, Swift 5.9 and iOS 17 SDK on macOS Ventura 13.5. That older Xcode is unsuitable for Sequoia. The phone must run iOS 17 or later. Choose a version that supports both your exact macOS and the phone. Examples for Sequoia follow.

| Installed macOS | Xcode example | Bundled iOS SDK |
|---|---|---|
| 15.0 or 15.1 | 16.2 | 18.2 |
| 15.2 | 16.3 | 18.4 |
| 15.3 through 15.5 | 16.4 | 18.5 |
| 15.6 or later in 15.x | 26.3 | 26.2 |

SDK version and device support are separate. Xcode 26.4 requires macOS Tahoe 26.2 or later. Check [Apple’s compatibility table](https://developer.apple.com/support/xcode/) and [older downloads](https://developer.apple.com/download/all/). Host minima and SDKs were cross-checked against [Xcode Releases](https://github.com/xcodereleases/data/tree/main/Sources/XCData). If the phone needs a newer Xcode, confirm the Mac model supports the required macOS before considering an upgrade.

## Checkout and unsigned build

Install full Xcode, launch once and install iOS support. Use a clean local copy of the reviewed repository containing the candidate commit. For the published development source, use the reviewed commit on [the migration branch](https://github.com/SmithSoftwareDev/HoursTrace_iOS/tree/migration/hourstrace-agpl-v3). The default branch and build workflow commit are separate. In Terminal, from that local repository, substitute the complete reviewed SHA below. Stop on any error or mismatch.

```sh
revision='<reviewed 40-character HoursTrace commit>'
git worktree add --detach ../HoursTrace-acceptance "$revision" &&
cd ../HoursTrace-acceptance &&
test "$(git rev-parse HEAD)" = "$revision" && git status --short --branch
```

If the check succeeds and the worktree is clean, continue in the same Terminal window. The technical project, target and scheme remain SplitHours.

```sh
sw_vers -productVersion
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
xcodebuild -version
xcodebuild -list -project SplitHours.xcodeproj
xcodebuild -project SplitHours.xcodeproj -scheme SplitHours -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
open SplitHours.xcodeproj
```

Adjust DEVELOPER_DIR and open the same Xcode if it has another name. If the scheme is missing, use **Product → Scheme → Manage Schemes → Autocreate Schemes Now** and select SplitHours. The generic build checks compilation only. Optional portable check on the Mac is `swift test`.

## Sign and install locally

1. In **Xcode → Settings → Accounts** add your Apple Account and complete authentication locally. Select the blue project, then **Targets → SplitHours → Signing & Capabilities**. Enable automatic signing, choose your **Personal Team** where available and use a unique disposable bundle ID such as `com.yourname.HoursTraceAcceptance`. Keep signing changes local.
2. Connect and unlock the iPhone by cable. Trust the Mac, select that iPhone as the run destination, and allow Xcode to pair it. When prompted, enable **Settings → Privacy & Security → Developer Mode**, restart and confirm. If prompted to trust your developer identity, use **General → VPN & Device Management** and verify the identity first.
3. Choose **Product → Build** and **Run**. Apple signing and first verification may require internet access. [Free provisioning](https://developer.apple.com/support/compare-memberships/) normally expires in seven days. Rebuild with the same team and bundle ID to refresh it. Back up before reinstalling. Never delete a working ledger to fix signing.

## Upgrade and naming checks

- [ ] Verify the home screen icon label and in-app title read **HoursTrace**. Check the proposed Files names start with `HoursTrace-backup-` and `HoursTrace-all-records-`. Restore a synthetic old-name SplitHours JSON backup. Compare record IDs, hours, rates, provenance, ledger zone, notes, transactions and totals after re-export.
- [ ] For a separate upgrade test, install Phase 6 with a disposable identity, enter synthetic data and verify an independent JSON backup in isolation. Install the candidate over it using the same signing team, effective bundle ID and application identifier, without deleting the old app. Check relaunch, records, previous-version recovery and Files exports. A fresh install cannot validate an upgrade. Never install over real records without a separate verified backup.

## Navigation and entry

- [ ] Try a swipe down and Cancel after changing each editor. Keep editing, then discard. Check Done with unsaved settings. Verify no changed records. Invalid input must show a visible error and retain the draft.
- [ ] Rapidly tap Save on a test payment and Save & Add Another on a shift. Each action should record exactly one entry. The next shift has no duration until edited. Cancel it, verify the first shift remains, then remove the test records.
- [ ] Launch to the hours-focused home. Check that the selected period is clear, hours are the largest value, and Add Hours is the most prominent action. Open Add Hours, the small transaction plus, and the Settings gear using VoiceOver. On a small iPhone with large Dynamic Type, check that text wraps, period selection remains available, and both actions can be reached.
- [ ] In Settings, open Hours history, Payments & expenses, and Summary details. Open and dismiss editors from both history and finances, then use Back and Done to reach home. Check that changes appear in both the relevant list and the home totals. Change periods in Summary details and confirm the home shows the same period when you return.
- [ ] Set the default to $15 in Settings with overtime off. In **Settings → Hours history**, use the calendar button to open Nov 9, 2026. Add 09:00–12:00 and tap **Save & Add Another**. Enter 14:00–17:00 and tap **Save**. Confirm the history and day view each show two intervals and 6 hours, and **Home** shows $90 in the corresponding week and month.
- [ ] Edit the first shift to end at 13:00. Confirm 7 hours and $105, then restore the original end time. Try an overlapping interval and a reversed interval. Both must be rejected. Try a break outside a shift and overlapping breaks. Both must be rejected.
- [ ] Use **Open day** on a date with no records and add a daily note. Confirm it appears in Hours history. Add and delete the only shift on that date. Force-close and reopen the app, then edit and delete the note. Confirm the day remains while the note exists and disappears when both the note and shifts are gone.
- [ ] Enter Nov 10 at 22:00 through 02:00 using **Move end to next day**, then add a timed break from 23:45–00:15. Confirm 1h 45m on each date and 3h 30m combined. Confirm both continuation labels are announced. Edit from the second day, verify the change on the first, then delete from either day and check both dates.

## Payments, expenses, and totals

- [ ] Use a disposable ledger containing only the two shifts from the $90 work example. Add $10 additional compensation using the small plus on Home. Use **Settings → Payments & expenses** to add a $15 reimbursable expense, a $7 non-reimbursable expense, and a $40 payment. Confirm the all-time outstanding balance is $75, with $7 shown separately. The work total and wages should stay at 6 hours and $90.
- [ ] Edit the payment to $50 and confirm a $65 all-time balance. Delete the payment, then add one for $125. Confirm the all-time balance is −$10.
- [ ] In Summary details, navigate to an empty week or month. Confirm the period balance shows zero and the all-time outstanding balance remains −$10. Select **All time** and verify the amounts against the finance ledger.
- [ ] In a fresh ledger at $15.30 per hour, add two one-minute shifts on separate days. Confirm each day estimates $0.26 and **All time** estimates $0.51. In a separate ledger with overtime on, confirm six eight-hour shifts in one workweek at $12 per hour total $624.

## Dates and historical rates

- [ ] With the ledger created in America/Chicago, log Nov 7, 2026 at 22:00 through Nov 8 at 02:00, and save a Nov 7 note. Change the device zone to Asia/Tokyo, restart, and verify the note, day and Sunday-start week splits, displayed shift times, and CSV timestamps stay in Chicago time.
- [ ] In a Chicago ledger, enter Mar 8, 2026 01:30 through 03:30 and verify one elapsed hour. Try the overnight shortcut from Mar 7 with an end clock of 02:30. It should ask for a valid end time. On Nov 1 select both occurrences of 01:30 in one shift and verify one elapsed hour and distinct offsets in CSV. Delete that test shift. Try 01:10–01:20 twice, once per occurrence. Verify both rows show different offsets in Hours history.
- [ ] In a fresh ledger, record an hour at a $15 default, change the default to $20, and record a second hour. Confirm the two shifts contribute $35. Edit the first shift's note and verify the total. Enable **Set historical rate** on that shift, enter $18, and verify the two shifts contribute $38. Confirm the CSV shows both rates.
- [ ] Switch the workweek start in Settings and confirm the weekly grouping changes as expected. Verify existing shift rates are preserved.

## Offline data, Files and recovery

- [ ] In Airplane Mode with Wi-Fi off, save and reopen records. Lock, wait, unlock and retry if needed. Confirm the ledger remains intact and the working and previous files are hidden from Files and Finder. Test launch, scrolling and Save with a larger synthetic ledger. Record freezes, crashes or delayed feedback.
- [ ] With Home on an empty week, cancel both exports. Expect no new success message. Export all CSV to a separate folder in On My iPhone. Check every category, timed break, rate source, zone, shift ID, daily note, and Total against All time. Include a quoted multiline note and a note beginning with `=1+2`. Inspect as plain text. Optionally repeat via iCloud Drive while online.
- [ ] Export JSON as A and record counts, hours, balance and rate settings. Add one $1 payment and export B. Cancel the file picker, then select A and cancel replacement. B must remain. Confirm replacement with A, relaunch, and compare records and totals with A. Without making any other save, recover the previous version. Relaunch and verify B, including the $1 difference. A filename or success message alone is insufficient.
- [ ] Try a disposable file containing only `{` with a .json extension and an unavailable provider file. Confirm an error and unchanged B. If the provider cannot be made unavailable, record that check as untested.
- [ ] For migration use the disposable acceptance files or synthetic inputs from `Tests/MigrationTests.swift` and `Tests/HistoricalStabilityTests.swift`. Check schemas 1 and 2, including one payment per positive advance, legacy estimate labels, unknown break times and inferred zone. Confirm schema 3 JSON round-trip after travel.

### Optional debugger check for device file protection

After two saves pause the running test app in Xcode. Inspect the built Info.plist for absent or false file-sharing and open-in-place flags, and the bundle for PrivacyInfo.xcprivacy. In the debugger console inspect only the protection attributes. Both should report NSFileProtectionComplete on a passcode-enabled test device.

```
expr -l Swift -- import Foundation
expr -l Swift -- let $dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
po try FileManager.default.attributesOfItem(atPath: $dir.appendingPathComponent("timesheet.json").path)[.protectionKey]
po try FileManager.default.attributesOfItem(atPath: $dir.appendingPathComponent("previous-timesheet.json").path)[.protectionKey]
```

## Report results

Return the recorded versions and commit, failed checklist step, exact synthetic inputs, ledger zone, expected and observed results, and whether relaunch reproduced it. For build failures include the first full compiler or signing diagnostic with file and line from Xcode’s Report navigator. Redact account names, paths with personal details, team and device identifiers, signing material and any private data. Stop on unexplained data changes. Keep the disposable backups separate and avoid further saves until investigated.
