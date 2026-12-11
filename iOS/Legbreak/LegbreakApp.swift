import SwiftUI

@main
struct LegbreakMobileApp: App {
    @State private var library = Library()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(library)
                .onChange(of: scenePhase) { _, phase in
                    // A new recording may have been made while away
                    if phase == .active { library.reload() }
                }
        }
    }
}
