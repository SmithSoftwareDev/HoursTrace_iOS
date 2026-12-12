# SplitHours Native v0.2 — Release candidate notes

## Verified
- Original native v0.1 archive preserved. All app and portable test source recovered from it.
- 48 Foundation unit tests executed under Linux Swift 6.2.1; zero failures. Includes all 35 earlier tests plus 13 reporting/CSV tests.
- Swift parser accepts all app and core sources. Xcode project and privacy manifest pass plist lint.
- No added dependencies, networking APIs, hosted assets, analytics, purchases, or timers.

## Not verified
- Apple SDK SwiftUI typechecking/build, code signing, iOS installation, native tab layout and date pickers, CSV/JSON export through Files, and on-device persistence/recovery. Requires Mac Xcode and an iPhone. No signed IPA included.
- HourKeep's actual individual screenshots could not be inspected; the UI is an original interpretation of the documented feature set, not a screenshot-matched clone.
- Calendar time zone and current rate affect displayed historical estimates. See README for exact rules and intentional scope boundaries.

No repository changes, GitHub Actions, or Dropbox writes were performed. The source project is self-contained.
