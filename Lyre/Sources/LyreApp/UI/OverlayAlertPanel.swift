import AppKit
import LyreCore
import SwiftUI

private final class KeyableAlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }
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
        let bundleID = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName })?.bundleIdentifier
        let view = OverlayAlertView(
            appName: appName,
            bundleID: bundleID,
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
        let inset = MaskedPanelFactory.shadowInset
        let cardWidth: CGFloat = 396
        let cardHeight: CGFloat = 164
        let content = MaskedPanelFactory.makeContainer(rootView: view, material: .popover, cornerRadius: 20)

        if panel == nil {
            let p = KeyableAlertPanel(
                contentRect: NSRect(x: 0, y: 0, width: cardWidth + inset * 2, height: cardHeight + inset * 2),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.autorecalculatesKeyViewLoop = false
            self.panel = p
        }

        guard let panel else { return }
        panel.contentView = content
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: v.midX - cardWidth * 0.5 - inset,
                y: v.maxY - cardHeight - v.height * 0.2 - inset
            ))
        }
        panel.makeFirstResponder(nil)
        panel.makeKeyAndOrderFront(nil)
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
    let appName: String
    let bundleID: String?
    let onCancel: () -> Void
    let onRunAnyway: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let bundleID {
                    AppIconView(bundleID: bundleID, size: 24)
                } else {
                    LyreMascotView(state: .paused, size: 22)
                }
                Text("\(appName) is already open")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
                LyreStatusPill(label: "Guard", color: LyreTheme.amber)
            }

            Text("Close \(appName) first so Lyre doesn't toggle it shut or fire steps into the wrong screen.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack {
                HStack(spacing: 4) { LyreKeycap("Esc"); Text("Cancel") }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Run Anyway", action: onRunAnyway)
                    .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .small))
                Button("Cancel", action: onCancel)
                    .buttonStyle(LyreActionButtonStyle(tone: .primary(), size: .small))
            }
        }
        .padding(18)
        .frame(width: 396, height: 164)
        .lyreFloatingShell(cornerRadius: 20)
        .focusEffectDisabled(true)
    }
}
