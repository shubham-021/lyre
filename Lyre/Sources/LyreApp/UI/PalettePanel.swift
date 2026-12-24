import AppKit
import LyreCore
import SwiftUI

private final class KeyablePalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class PalettePanelController: ObservableObject {
    private let model: LyreAppModel
    private var panel: KeyablePalettePanel?
    private var previousApp: NSRunningApplication?
    private var localKeyMonitor: Any?

    @Published var activeAppBundleID: String?
    @Published var activeAppName: String?
    @Published var searchText = ""
    @Published var selectedIndex = 0

    init(model: LyreAppModel) {
        self.model = model
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    var filteredMacros: [LyreMacro] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visible = model.macros.filter { $0.trigger.showInPalette }
        let ranked = visible.sorted { lhs, rhs in
            let lMatch = lhs.scope.lockedBundleID != nil && lhs.scope.lockedBundleID == activeAppBundleID
            let rMatch = rhs.scope.lockedBundleID != nil && rhs.scope.lockedBundleID == activeAppBundleID
            if lMatch != rMatch { return lMatch }
            return lhs.updatedAt > rhs.updatedAt
        }
        guard !query.isEmpty else { return ranked }
        return ranked.filter { macro in
            if macro.name.lowercased().contains(query) { return true }
            if let app = macro.scope.lockedAppName?.lowercased(), app.contains(query) { return true }
            return macro.steps.contains { $0.userFriendlyLabel.lowercased().contains(query) }
        }
    }

    func toggle() {
        if isVisible {
            hide(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        let fm = NSWorkspace.shared.frontmostApplication
        if fm?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = fm
            activeAppBundleID = fm?.bundleIdentifier
            activeAppName = fm?.localizedName
        }
        searchText = ""
        selectedIndex = 0

        if panel == nil {
            let content = MaskedPanelFactory.makeContainer(
                rootView: PaletteView(model: model, controller: self),
                material: .popover,
                cornerRadius: 18
            )
            let panel = KeyablePalettePanel(
                contentRect: NSRect(x: 0, y: 0, width: 472, height: 344),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.contentView = content
            panel.invalidateShadow()
            self.panel = panel
        }

        if let panel, let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.midX - panel.frame.width * 0.5
            let y = visible.maxY - panel.frame.height - visible.height * 0.16
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            panel.makeKeyAndOrderFront(nil)
            panel.invalidateShadow()
            NSApp.activate(ignoringOtherApps: true)
        }

        installKeyMonitor()
    }

    func hide(restoreFocus: Bool = false) {
        removeKeyMonitor()
        panel?.orderOut(nil)
        if restoreFocus {
            previousApp?.activate()
        } else {
            NSApp.deactivate()
        }
    }

    func runSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        run(macro: list[idx])
    }

    func run(macro: LyreMacro) {
        let targetApp = previousApp
        hide(restoreFocus: false)
        if macro.hasPromptBeforeRun {
            model.play(macro, targetPreviousApp: targetApp)
            return
        }
        targetApp?.activate()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            self?.model.play(macro, targetPreviousApp: targetApp)
        }
    }

    func editSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        let macroID = list[idx].id
        hide(restoreFocus: false)
        model.openStepEditor(macroID: macroID)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.keyCode == 14 && event.modifierFlags.contains(.command) {
                self.editSelected()
                return nil
            }
            switch event.keyCode {
            case 53:
                self.hide(restoreFocus: true)
                return nil
            case 125:
                let count = self.filteredMacros.count
                if count > 0 { self.selectedIndex = min(self.selectedIndex + 1, count - 1) }
                return nil
            case 126:
                let count = self.filteredMacros.count
                if count > 0 { self.selectedIndex = max(self.selectedIndex - 1, 0) }
                return nil
            case 36, 76:
                self.runSelected()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

private struct PaletteView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject var controller: PalettePanelController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = controller.filteredMacros
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LyreMascotView(state: model.mascotState, size: 20)
                TextField("Search moves…", text: $controller.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($searchFocused)
                    .onChange(of: controller.searchText) { _, _ in
                        controller.selectedIndex = 0
                    }
                if let appName = controller.activeAppName {
                    Text(appName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            if items.isEmpty {
                VStack(spacing: 8) {
                    Text(model.macros.isEmpty ? "No moves learned yet." : "No matching moves.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if model.macros.isEmpty {
                        Button("Record Move") {
                            controller.hide(restoreFocus: true)
                            model.startRecording()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, macro in
                            let isSelected = idx == controller.selectedIndex
                            let isAppMatch = macro.scope.lockedBundleID != nil && macro.scope.lockedBundleID == controller.activeAppBundleID
                            Button {
                                controller.run(macro: macro)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isAppMatch ? "scope" : "play.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(isAppMatch ? LyreTheme.accent : .secondary)
                                        .frame(width: 14)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(macro.name)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Text(subtitle(for: macro, isAppMatch: isAppMatch))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if macro.hasPromptBeforeRun {
                                        Image(systemName: "text.cursor")
                                            .font(.system(size: 10))
                                            .foregroundStyle(LyreTheme.accent)
                                    }
                                    if let hk = macro.trigger.hotkey {
                                        LyreKeycap(HotkeyDisplay.string(for: hk))
                                    }
                                    Image(systemName: macro.execution.timingMode == .recorded ? "clock.fill" : "bolt.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(macro.execution.timingMode == .recorded ? LyreTheme.accent : .secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    isSelected ? LyreTheme.rowHoverFill(for: colorScheme) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering { controller.selectedIndex = idx }
                            }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.hidden)
            }

            Divider()

            HStack(spacing: 10) {
                HStack(spacing: 4) { LyreKeycap("↵"); Text("Run") }
                HStack(spacing: 4) { LyreKeycap("⌘E"); Text("Edit") }
                HStack(spacing: 4) { LyreKeycap("↑↓"); Text("Move") }
                HStack(spacing: 4) { LyreKeycap("Esc"); Text("Close") }
                Spacer()
                Button("Record") {
                    controller.hide(restoreFocus: true)
                    model.startRecording()
                }
                .buttonStyle(.plain)
                .foregroundStyle(LyreTheme.accent)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .padding(8)
        .frame(width: 472, height: 344)
        .background(LyreTheme.shellTint(for: colorScheme))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear {
            searchFocused = true
        }
    }

    private func subtitle(for macro: LyreMacro, isAppMatch: Bool) -> String {
        let countText = "\(macro.steps.count) step\(macro.steps.count == 1 ? "" : "s")"
        if let app = macro.scope.lockedAppName {
            return isAppMatch ? "\(app) · Active · \(countText)" : "\(app) · \(countText)"
        }
        return countText
    }
}
