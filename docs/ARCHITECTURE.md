# Architecture and development

The SwiftUI iPhone application and its state management live in `Sources/App`; the Xcode project includes those files and the Foundation-based code in `Sources/Core`. The portable Swift package builds the core and runs `Tests` on Linux. Assets are in `SplitHours/Assets.xcassets`. The existing README and test plan describe the baseline and local Apple build and device checks.

Run `swift test` with Swift 6.0 on Linux. CI uses the Swift 6.0 Jammy container on ubuntu-24.04. The package declares Swift tools 5.9. Apple compilation, signing, and physical-device verification require a local Mac and Xcode and are outside CI.

The supplied v0.2 baseline does not establish that every final product requirement is implemented. Evaluate data models, overnight allocation, exports, independent daily notes, and the separate financial ledger in later phases before using real records.
