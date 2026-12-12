// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SplitHoursLogic",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "SplitHoursLogic", targets: ["SplitHoursLogic"])],
    targets: [
        .target(name: "SplitHoursLogic", path: "Sources",
                exclude: ["App/BackupFile.swift", "App/ContentView.swift", "App/LedgerEditors.swift",
                          "App/PrivacyInfo.xcprivacy", "App/SettingsView.swift", "App/ShiftEditorView.swift",
                          "App/SplitHoursApp.swift"]),
        .testTarget(name: "SplitHoursLogicTests", dependencies: ["SplitHoursLogic"], path: "Tests")
    ]
)
