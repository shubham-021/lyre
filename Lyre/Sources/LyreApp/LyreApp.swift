import AppKit
import SwiftUI

@main
struct LyreApp: App {
    @StateObject private var model = LyreAppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            LyrePopoverView(model: model)
        } label: {
            Image(nsImage: LyreMenuBarIcon.image(for: model.mascotState))
        }
        .menuBarExtraStyle(.window)
    }
}
