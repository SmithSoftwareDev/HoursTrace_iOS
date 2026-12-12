import SwiftUI

@main
@MainActor
struct SplitHoursApp: App {
    @StateObject private var store = TimesheetStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active { store.refreshFromDisk() }
                }
        }
    }
}
