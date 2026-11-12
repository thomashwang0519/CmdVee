import SwiftData
import SwiftUI

@main
struct ClipManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
                .modelContainer(appDelegate.modelContainer)
        }
    }
}
