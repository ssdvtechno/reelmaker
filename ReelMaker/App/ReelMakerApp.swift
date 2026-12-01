import AppKit
import SwiftUI

@main
struct ReelMakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Reel Maker", id: "main") {
            ContentView()
                .frame(minWidth: 820, minHeight: 680)
        }
        .defaultSize(width: 1040, height: 900)
        .windowResizability(.contentMinSize)
    }
}

extension Notification.Name {
    /// Posted with `[URL]` when files are opened from Finder, the Dock or `open -a`.
    static let reelOpenFiles = Notification.Name("ReelMaker.openFiles")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Files that arrive before the window exists (e.g. launching by opening a file).
    static var pendingURLs: [URL] = []

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.pendingURLs.append(contentsOf: urls)
        NotificationCenter.default.post(name: .reelOpenFiles, object: nil)
    }
}
