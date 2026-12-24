import AppKit
import SwiftUI

@MainActor
final class SnagNoticePanelController {
    enum Severity {
        case amber
        case vermilion
    }

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        message: String,
        severity: Severity,
        actionLabel: String? = nil,
        durationSeconds: Double = 5.0,
        onAction: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()

        let view = SnagNoticeView(
            message: message,
            severity: severity,
            actionLabel: actionLabel,
            onAction: { [weak self] in
                self?.hide()
                onAction?()
            },
            onDismiss: { [weak self] in
                self?.hide()
            }
        )
        let inset = MaskedPanelFactory.shadowInset
        let content = MaskedPanelFactory.makeContainer(rootView: view, material: .hudWindow, cornerRadius: 16)

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 350 + inset * 2, height: 60 + inset * 2),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.hidesOnDeactivate = false
            self.panel = p
        }

        guard let panel else { return }
        panel.contentView = content
        let fitting = content.fittingSize
        let cardWidth = min(max(fitting.width - inset * 2, 290), 420)
        let cardHeight = min(max(fitting.height - inset * 2, 48), 112)
        panel.setContentSize(NSSize(width: cardWidth + inset * 2, height: cardHeight + inset * 2))

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: v.maxX - cardWidth - 16 - inset,
                y: v.maxY - cardHeight - 16 - inset
            ))
        }
        panel.orderFrontRegardless()

        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(durationSeconds * 1000)))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }
}

private struct SnagNoticeView: View {
    let message: String
    let severity: SnagNoticePanelController.Severity
    let actionLabel: String?
    let onAction: () -> Void
    let onDismiss: () -> Void

    private var borderTint: Color {
        (severity == .vermilion ? LyreTheme.vermilion : LyreTheme.amber).opacity(0.45)
    }

    var body: some View {
        HStack(spacing: 10) {
            LyreMascotView(state: severity == .vermilion ? .snag : .paused, size: 19)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)

            Spacer(minLength: 4)

            if let actionLabel {
                Button(actionLabel, action: onAction)
                    .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .mini))
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .noFocusRing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minWidth: 290, maxWidth: 420)
        .lyreFloatingShell(cornerRadius: 16, borderColor: borderTint)
        .focusEffectDisabled(true)
    }
}
