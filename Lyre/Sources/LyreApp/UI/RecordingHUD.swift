import AppKit
import SwiftUI

@MainActor
final class RecordingHUDController {
    private let model: LyreAppModel
    private var panel: NSPanel?

    init(model: LyreAppModel) {
        self.model = model
    }

    func show() {
        if panel == nil {
            let content = MaskedPanelFactory.makeContainer(
                rootView: RecordingHUDView(model: model),
                material: .hudWindow,
                cornerRadius: 23
            )
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 390, height: 46),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.contentView = content
            panel.invalidateShadow()
            self.panel = panel
        }

        guard let panel else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.midX - panel.frame.width * 0.5
            let y = visible.maxY - panel.frame.height - 14
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var model: LyreAppModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            LyreMascotView(state: model.mascotState, size: 20)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(statusText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(model.secureInputPaused ? LyreTheme.amber : .primary)
                    Text("\(model.liveStepCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(model.liveAppChain.isEmpty ? "double-Esc or ⌃⌥⌘." : model.liveAppChain.joined(separator: " → "))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 112, alignment: .leading)

            Spacer(minLength: 4)

            Button {
                model.togglePauseRecording()
            } label: {
                Image(systemName: model.isRecordingPaused ? "play.fill" : "pause.fill")
                    .font(.caption)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(model.isRecordingPaused ? "Resume" : "Pause")

            Button {
                model.undoLastRecordedStep()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.caption)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(model.liveRawCount == 0)
            .help("Undo last event")

            Button {
                model.stopRecording()
            } label: {
                Text("Stop")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(LyreTheme.vermilion, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(width: 390, height: 46)
        .overlay {
            Capsule()
                .strokeBorder(LyreTheme.subtleBorder(for: colorScheme), lineWidth: 0.75)
        }
    }

    private var statusText: String {
        if model.secureInputPaused { return "Password Guard" }
        return model.isRecordingPaused ? "Paused" : "Watching"
    }
}
