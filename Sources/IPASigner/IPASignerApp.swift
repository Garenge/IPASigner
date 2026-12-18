import AppKit
import SwiftUI

@main
struct IPASignerApp: App {
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private var initialWindowWidth: CGFloat {
        UserDefaults.standard.bool(forKey: "IPASigner.showLogPanel") ? 940 : 560
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: initialWindowWidth, height: 650)
        .windowResizability(.contentMinSize)
    }
}
