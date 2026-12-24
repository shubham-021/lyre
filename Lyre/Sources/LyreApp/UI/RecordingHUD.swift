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
            let hosting = LyreHostingView(rootView: RecordingHUDView(model: model))
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor

            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 392, height: 64),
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
            // Center the resting capsules horizontally while reserving the trailing slot for hover controls.
            let x = visible.midX - 149
            let y = visible.maxY - panel.frame.height - 8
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
    @State private var isHovering = false
    @State private var hoveringDiscard = false
    @State private var hoveringReset = false
    @State private var hoveringSave = false
    @State private var pulseDot = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    private var elapsedLabel: String {
        let secs = Int(model.recordingElapsedSeconds(at: now))
        if secs < 60 {
            return String(format: "0:%02d", secs)
        }
        let mins = secs / 60
        if mins < 60 {
            return "\(mins) min"
        }
        return "\(mins / 60)h \(mins % 60)m"
    }

    private var activeAppBundleID: String? {
        guard let lastName = model.liveAppChain.last else { return nil }
        return NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == lastName })?.bundleIdentifier
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.discardRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hoveringDiscard ? LyreTheme.vermilion : Color.primary)
                    .frame(width: 42, height: 42)
                    .background {
                        GlassCapsuleBackground(
                            material: .hudWindow,
                            rimColor: hoveringDiscard ? LyreTheme.vermilion.opacity(0.65) : nil
                        )
                    }
            }
            .buttonStyle(.plain)
            .noFocusRing()
            .onHover { hoveringDiscard = $0 }
            .help("Discard Recording (close without saving)")

            Button {
                model.resetRecording()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(hoveringReset ? LyreTheme.amber : Color.primary)
                    .frame(width: 42, height: 42)
                    .background {
                        GlassCapsuleBackground(
                            material: .hudWindow,
                            rimColor: hoveringReset ? LyreTheme.amber.opacity(0.65) : nil
                        )
                    }
            }
            .buttonStyle(.plain)
            .noFocusRing()
            .onHover { hoveringReset = $0 }
            .help("Reset Recording (clear steps and start again)")

            Button {
                model.stopRecording()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hoveringSave ? LyreTheme.liveGreen : LyreTheme.liveGreen.opacity(0.92))
                    .frame(width: 42, height: 42)
                    .background {
                        GlassCapsuleBackground(
                            material: .hudWindow,
                            rimColor: hoveringSave ? LyreTheme.liveGreen.opacity(0.65) : nil
                        )
                    }
            }
            .buttonStyle(.plain)
            .noFocusRing()
            .onHover { hoveringSave = $0 }
            .help("Save Recording (double-Esc or ⌃⌥⌘.)")

            stepRingBadge

            HStack(spacing: 7) {
                if model.secureInputPaused || model.isRecordingPaused {
                    Image(systemName: model.secureInputPaused ? "lock.fill" : "pause.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LyreTheme.amber)
                } else if let bid = activeAppBundleID {
                    AppIconView(bundleID: bid, size: 15)
                } else {
                    Circle()
                        .fill(LyreTheme.accent)
                        .frame(width: 7, height: 7)
                        .opacity(pulseDot ? 1.0 : 0.42)
                }

                Text(model.secureInputPaused ? "Paused" : elapsedLabel)
                    .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(model.isRecordingPaused || model.secureInputPaused ? LyreTheme.amber : Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background { GlassCapsuleBackground(material: .hudWindow) }
            .help(model.liveAppChain.isEmpty ? "Drag to move HUD" : model.liveAppChain.joined(separator: " → "))

            // Hover-only secondary controls mounted conditionally so no ghost glass sits at rest.
            ZStack(alignment: .leading) {
                if isHovering {
                    HStack(spacing: 6) {
                        Button {
                            model.togglePauseRecording()
                        } label: {
                            Image(systemName: model.isRecordingPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(model.isRecordingPaused ? LyreTheme.amber : Color.primary)
                                .frame(width: 34, height: 34)
                                .background {
                                    GlassCapsuleBackground(material: .hudWindow, shadowRadius: 6, shadowY: 2)
                                }
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                        .help(model.isRecordingPaused ? "Resume" : "Pause")

                        Button {
                            model.undoLastRecordedStep()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(model.liveRawCount > 0 ? Color.primary : Color.secondary.opacity(0.42))
                                .frame(width: 34, height: 34)
                                .background {
                                    GlassCapsuleBackground(material: .hudWindow, shadowRadius: 6, shadowY: 2)
                                }
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                        .disabled(model.liveRawCount == 0)
                        .help("Undo last event")
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
                }
            }
            .frame(width: 74, height: 42, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(width: 392, height: 64, alignment: .leading)
        .focusEffectDisabled(true)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
        .onReceive(timer) { date in
            now = date
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulseDot = true
            }
        }
        .contextMenu {
            Button(model.isRecordingPaused ? "Resume Recording" : "Pause Recording") {
                model.togglePauseRecording()
            }
            Button("Undo Last Event") {
                model.undoLastRecordedStep()
            }
            .disabled(model.liveRawCount == 0)
            Button("Reset Recording") {
                model.resetRecording()
            }
            Divider()
            Button("Save Recording") {
                model.stopRecording()
            }
            Button("Discard Recording", role: .destructive) {
                model.discardRecording()
            }
        }
    }

    private var stepRingBadge: some View {
        let isAmber = model.isRecordingPaused || model.secureInputPaused
        let ringColor: Color = isAmber ? LyreTheme.amber : LyreTheme.accent
        let progress = min(max(Double(model.liveStepCount) / 8.0, model.liveStepCount == 0 ? 0.14 : 0.25), 0.94)

        return ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.14), lineWidth: 2.5)
                .padding(2)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(2)
                .animation(.easeOut(duration: 0.26), value: progress)

            Text("\(model.liveStepCount)")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(isAmber ? LyreTheme.amber : Color.primary)
        }
        .frame(width: 42, height: 42)
        .background {
            GlassCapsuleBackground(material: .hudWindow, rimColor: Color.clear)
        }
        .help("\(model.liveStepCount) step\(model.liveStepCount == 1 ? "" : "s") captured")
    }
}
