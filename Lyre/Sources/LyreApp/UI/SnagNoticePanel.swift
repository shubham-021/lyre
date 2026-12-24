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
        let content = MaskedPanelFactory.makeContainer(rootView: view, material: .hudWindow, cornerRadius: 16)

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 60),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.hidesOnDeactivate = false
            self.panel = p
        }

        guard let panel else { return }
        panel.contentView = content
        let fitting = content.fittingSize
        let width = min(max(fitting.width, 280), 400)
        let height = min(max(fitting.height, 48), 110)
        panel.setContentSize(NSSize(width: width, height: height))

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.maxX - width - 14, y: v.maxY - height - 14))
        }
        panel.orderFrontRegardless()
        panel.invalidateShadow()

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
    @Environment(\.colorScheme) private var colorScheme
    let message: String
    let severity: SnagNoticePanelController.Severity
    let actionLabel: String?
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            LyreMascotView(state: severity == .vermilion ? .snag : .paused, size: 18)

            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)

            Spacer(minLength: 4)

            if let actionLabel {
                Button(actionLabel, action: onAction)
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 280, maxWidth: 400)
        .background(LyreTheme.shellTint(for: colorScheme))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    (severity == .vermilion ? LyreTheme.vermilion : LyreTheme.amber).opacity(0.5),
                    lineWidth: 1
                )
        }
    }
}
