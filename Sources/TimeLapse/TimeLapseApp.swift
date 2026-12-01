import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct TimeLapseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = TimeLapseModel()

    var body: some Scene {
        Window("Time-Lapse", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.camera)
        }
        .defaultSize(width: 1040, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Export Frames Folder to MP4…") {
                    model.chooseFolderAndExport()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
    }
}
