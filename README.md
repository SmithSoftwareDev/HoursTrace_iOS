# HoursTrace

HoursTrace is an offline work log for iPhone, built with SwiftUI. Record shifts and unpaid breaks, estimate wages, and keep track of payments and work expenses in one place.

## Project status

HoursTrace is a development candidate. Build and sign it in Xcode, then complete the [iPhone acceptance tests](TEST_PLAN.md) before relying on it for paid work.

## Features

- Record multiple shifts per day and log unpaid breaks with start and end times.
- Review hours and estimated wages by day, week, two-week cycle, month, or across all records.
- Configure hourly rates, the start of the workweek, and optional weekly overtime estimates.
- Keep daily notes and track payments, additional compensation, and reimbursable expenses.
- Export CSV reports and save restorable JSON backups.

## Build and test

1. Open `SplitHours.xcodeproj` in Xcode on a Mac. The Xcode project and scheme still use the original internal name.
2. Select the `SplitHours` scheme and configure your development team under **Signing & Capabilities**. Use a separate bundle identifier for a disposable test installation if you already have ledger data on the device.
3. Select your iPhone as the run destination, then build and run the app.
4. Follow the [device test plan](TEST_PLAN.md) using disposable records.

Run the portable tests with Swift 6.0:

```sh
swift test
```

See the [architecture notes](docs/ARCHITECTURE.md) for wage calculations, time-zone handling, storage, and migration from older versions.

## Privacy and backups

HoursTrace stores the ledger locally on your iPhone as unencrypted JSON. The app works offline without an account or automatic cloud sync.

Use **Settings & Backup → Export JSON backup** before uninstalling, upgrading, or changing the bundle identifier. Save the backup under **On My iPhone** or choose **iCloud Drive** to sync that copy through Apple’s services.

## License

HoursTrace is licensed under the [GNU Affero General Public License, version 3 (AGPLv3)](LICENSE).
