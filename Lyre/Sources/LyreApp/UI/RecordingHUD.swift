import AppKit
import Combine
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
            let hosting = NSHostingView(rootView: RecordingHUDView(model: model))
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor

            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 64),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.contentView = hosting
            self.panel = panel
        }

        guard let panel else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            // Align the 3 resting capsules around screen center; hover controls extend right.
            let x = visible.midX - 116
            let y = visible.maxY - panel.frame.height - 6
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var model: LyreAppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var hoveringStop = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    private var elapsedLabel: String {
        guard let start = model.recordingStartedAt else { return "0:00" }
        let secs = max(0, Int(now.timeIntervalSince(start)))
        if secs < 60 {
            return String(format: "0:%02d", secs)
        }
        let mins = secs / 60
        if mins < 60 {
            return "\(mins) min"
        }
        return "\(mins / 60)h \(mins % 60)m"
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.stopRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(hoveringStop ? LyreTheme.vermilion : Color.primary)
                    .frame(width: 42, height: 42)
                    .background {
                        GlassCapsuleBackground(
                            material: .hudWindow,
                            rimColor: hoveringStop ? LyreTheme.vermilion.opacity(0.65) : nil
                        )
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .onHover { hoveringStop = $0 }
            .help("Stop Recording (double-Esc or ⌃⌥⌘.)")

            stepRingBadge

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: model.secureInputPaused ? "lock.fill" : (model.isRecordingPaused ? "pause.circle" : "clock"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(model.secureInputPaused || model.isRecordingPaused ? LyreTheme.amber : .secondary)

                    Text(model.secureInputPaused ? "Paused" : elapsedLabel)
                        .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule()
                            .fill(Color.primary.opacity(0.42))
                            .frame(width: 1.8, height: 14)
                    }
                }
                .padding(.leading, 4)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background { GlassCapsuleBackground(material: .hudWindow) }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16), radius: 8, y: 3)
            .help(model.liveAppChain.isEmpty ? "Drag to move HUD" : model.liveAppChain.joined(separator: " → "))

            // Hover-only secondary controls keep the resting silhouette strictly 3 pieces.
            HStack(spacing: 6) {
                Button {
                    model.togglePauseRecording()
                } label: {
                    Image(systemName: model.isRecordingPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background { GlassCapsuleBackground(material: .hudWindow) }
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .help(model.isRecordingPaused ? "Resume" : "Pause")

                Button {
                    model.undoLastRecordedStep()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(model.liveRawCount > 0 ? Color.primary : Color.secondary.opacity(0.45))
                        .frame(width: 34, height: 34)
                        .background { GlassCapsuleBackground(material: .hudWindow) }
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .disabled(model.liveRawCount == 0)
                .help("Undo last event")
            }
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .animation(.easeOut(duration: 0.16), value: isHovering)
        }
        .padding(.horizontal, 10)
        .frame(width: 320, height: 64, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onReceive(timer) { date in
            now = date
        }
        .contextMenu {
            Button(model.isRecordingPaused ? "Resume Recording" : "Pause Recording") {
                model.togglePauseRecording()
            }
            Button("Undo Last Event") {
                model.undoLastRecordedStep()
            }
            .disabled(model.liveRawCount == 0)
            Divider()
            Button("Stop Recording", role: .destructive) {
                model.stopRecording()
            }
        }
    }

    private var stepRingBadge: some View {
        let isAmber = model.isRecordingPaused || model.secureInputPaused
        let ringColor: Color = isAmber ? LyreTheme.amber : Color.primary
        let progress = min(max(Double(model.liveStepCount) / 8.0, model.liveStepCount == 0 ? 0.16 : 0.25), 0.92)

        return ZStack {
            GlassCapsuleBackground(material: .hudWindow, rimColor: Color.clear)

            Circle()
                .stroke(Color.primary.opacity(0.16), lineWidth: 2.6)
                .padding(1.5)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(1.5)
                .animation(.easeOut(duration: 0.28), value: progress)

            Text("\(model.liveStepCount)")
                .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(isAmber ? LyreTheme.amber : .primary)
        }
        .frame(width: 42, height: 42)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16), radius: 8, y: 3)
        .help("\(model.liveStepCount) step\(model.liveStepCount == 1 ? "" : "s") captured")
    }
}
