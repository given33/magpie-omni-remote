import SwiftUI
import SwiftData

@main
struct MagpieOmniApp: App {
    @UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self) private var expoDelegate
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            OmniShell()
                .environment(appModel)
        }
        .modelContainer(for: Connection.self)
    }
}