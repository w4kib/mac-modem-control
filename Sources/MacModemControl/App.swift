import SwiftUI
import ModemControlCore
import ModemControlUI

/// One window and no way to open another, so closing it quits (and the quit handler stops the modems).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MacModemControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var station = Station()

    var body: some Scene {
        WindowGroup("Mac Modem Control") {
            ContentView()
                .environmentObject(station)
                .frame(minWidth: 760, minHeight: 520)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    station.stopAll()
                }
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
