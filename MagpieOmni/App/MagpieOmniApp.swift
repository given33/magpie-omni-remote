import SwiftUI
import SwiftData

@main
struct MagpieOmniApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            OmniShell()
                .environment(appModel)
        }
        .modelContainer(for: Connection.self)
    }
}