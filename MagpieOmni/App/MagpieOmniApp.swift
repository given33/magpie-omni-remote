import SwiftUI
import SwiftData

@main
struct MagpieOmniApp: App {
    @UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self) private var expoDelegate
    @State private var appModel = AppModel()
    @State private var t3 = T3DomainStore()
    @AppStorage(DeviceAppearance.modeKey) private var mode = "system"
    @AppStorage(DeviceAppearance.accentKey) private var accent = DeviceAppearance.original

    var body: some Scene {
        WindowGroup {
            OmniShell()
                .environment(appModel)
                .environment(t3)
                .preferredColorScheme(DeviceAppearance.scheme(mode))
                .tint(MagpieTheme.accent)
                .onChange(of: accent) { _, value in DeviceAccent.shared.apply(value) }
        }
        .modelContainer(for: Connection.self)
    }
}
