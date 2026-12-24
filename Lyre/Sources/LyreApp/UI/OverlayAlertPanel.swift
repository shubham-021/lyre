import AppKit
import LyreCore
import SwiftUI

private final class KeyableAlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class OverlayAlertPanelController {
    private let model: LyreAppModel
    private var panel: KeyableAlertPanel?
    private var localKeyMonitor: Any?

    init(model: LyreAppModel) {
        self.model = model
    }

    func show(
        macro: LyreMacro,
        appName: String,
        textOverrides: [UUID: String],
        previousApp: NSRunningApplication?
    ) {
        let view = OverlayAlertView(
            appName: appName,
            onCancel: { [weak self] in
                self?.hide()
                previousApp?.activate()
            },
            onRunAnyway: { [weak self] in
                self?.hide()
                previousApp?.activate()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(90))
                    self?.model.play(
                        macro,
                        bypassPrompt: true,
                        allowAlreadyOpenOverlay: true,
                        textOverrides: textOverrides,
                        targetPreviousApp: previousApp
                    )
                }
            }
        )
        let content = MaskedPanelFactory.makeContainer(rootView: view, material: .popover, cornerRadius: 18)

        if panel == nil {
            let p = KeyableAlertPanel(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 158),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            self.panel = p
        }

        guard let panel else { return }
        panel.contentView = content
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.midX - 190, y: v.maxY - 158 - v.height * 0.2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        NSApp.activate(ignoringOtherApps: true)

        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isVisible == true else { return event }
            if event.keyCode == 53 {
                self.hide()
                previousApp?.activate()
                return nil
            }
            return event
        }
    }

    private func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
        NSApp.deactivate()
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

private struct OverlayAlertView: View {
    @Environment(\.colorScheme) private var colorScheme
    let appName: String
    let onCancel: () -> Void
    let onRunAnyway: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LyreMascotView(state: .paused, size: 22)
                Text("\(appName) is already open")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }

            Text("Close \(appName) first so Lyre doesn't close it or fire steps into the wrong screen.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Run Anyway", action: onRunAnyway)
                    .controlSize(.small)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.borderedProminent)
                    .tint(LyreTheme.accent)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 380, height: 158)
        .background(LyreTheme.shellTint(for: colorScheme))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 1)
        }
    }
}
