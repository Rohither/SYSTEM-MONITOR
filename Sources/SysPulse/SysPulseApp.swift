import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct SysPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = TelemetryStore()

    var body: some Scene {
        Window("SYSTEM MONITOR", id: "dashboard") {
            ContentView(store: store)
                .onAppear {
                    appDelegate.onTerminate = { [store] in
                        Task { @MainActor in
                            store.shutdown()
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About SYSTEM MONITOR") {
                    let credits = NSAttributedString(
                        string: "Concept, design and created by : Remesh Chanakya\nchanakyavisuals@gmail.com",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ]
                    )
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "SYSTEM MONITOR",
                        .applicationVersion: "1.0.0",
                        .credits: credits
                    ])
                }
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
