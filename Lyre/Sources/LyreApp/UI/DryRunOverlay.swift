import AppKit
import LyreCore
import SwiftUI

struct DryRunBeacon: Identifiable {
    let id: UUID
    let stepNumber: Int
    let label: String
    let tier: String?
    let localPoint: CGPoint
    var isCurrent: Bool
}

@MainActor
final class DryRunDisplayState: ObservableObject {
    @Published var beacons: [DryRunBeacon] = []
    @Published var bannerText: String?
    @Published var bannerIsIssue = false
}

@MainActor
final class DryRunOverlayController {
    var onWindowNumbersChanged: ((Set<Int>) -> Void)?
    private var windows: [ObjectIdentifier: (window: NSWindow, state: DryRunDisplayState)] = [:]
    private var sequenceTask: Task<Void, Never>?

    func play(macroName: String, targets: [DryRunTarget]) {
        cancel()
        guard let primary = NSScreen.screens.first else { return }

        sequenceTask = Task { @MainActor [weak self] in
            guard let self else { return }

            let visualTargets = targets.filter { $0.screenPoint != nil || $0.errorMessage != nil }
            if visualTargets.isEmpty {
                self.showBanner(on: primary, text: "Dry Run · \(macroName) has no visible click spots", isIssue: true)
                try? await Task.sleep(for: .milliseconds(1600))
                guard !Task.isCancelled else { return }
                self.hideAll()
                return
            }

            for (visualIdx, target) in visualTargets.enumerated() {
                guard !Task.isCancelled else { return }
                let stepNum = target.stepIndex + 1

                if let pt = target.screenPoint {
                    // Convert Quartz top-left coordinates to AppKit bottom-left coordinates.
                    let appKitPt = CGPoint(x: pt.x, y: primary.frame.maxY - pt.y)
                    let targetScreen = NSScreen.screens.first { $0.frame.contains(appKitPt) } ?? primary
                    let key = ObjectIdentifier(targetScreen)
                    let entry = self.windowEntry(for: targetScreen, key: key)

                    for idx in entry.state.beacons.indices {
                        entry.state.beacons[idx].isCurrent = false
                    }
                    let localPt = CGPoint(
                        x: appKitPt.x - targetScreen.frame.minX,
                        y: targetScreen.frame.maxY - appKitPt.y
                    )
                    entry.state.beacons.append(DryRunBeacon(
                        id: target.id,
                        stepNumber: stepNum,
                        label: target.label,
                        tier: target.tier,
                        localPoint: localPt,
                        isCurrent: true
                    ))
                    entry.window.orderFrontRegardless()

                    let tierSuffix = target.tier.map { " · \($0)" } ?? ""
                    self.showBanner(
                        on: primary,
                        text: "Dry Run · \(visualIdx + 1)/\(visualTargets.count)\(tierSuffix): \(target.label)",
                        isIssue: false
                    )
                } else {
                    let err = target.errorMessage ?? target.label
                    self.showBanner(
                        on: primary,
                        text: "Dry Run · \(visualIdx + 1)/\(visualTargets.count) · Step \(stepNum): \(err)",
                        isIssue: true
                    )
                }

                try? await Task.sleep(for: .milliseconds(720))
            }

            guard !Task.isCancelled else { return }
            self.showBanner(on: primary, text: "Dry Run finished — no clicks or keys fired", isIssue: false)
            try? await Task.sleep(for: .milliseconds(1150))
            guard !Task.isCancelled else { return }
            self.hideAll()
        }
    }

    func cancel() {
        sequenceTask?.cancel()
        sequenceTask = nil
        hideAll()
    }

    private func showBanner(on screen: NSScreen, text: String, isIssue: Bool) {
        let key = ObjectIdentifier(screen)
        let entry = windowEntry(for: screen, key: key)
        entry.state.bannerText = text
        entry.state.bannerIsIssue = isIssue
        entry.window.orderFrontRegardless()
    }

    private func hideAll() {
        for entry in windows.values {
            entry.state.beacons.removeAll()
            entry.state.bannerText = nil
            entry.state.bannerIsIssue = false
            entry.window.orderOut(nil)
        }
    }

    private func windowEntry(for screen: NSScreen, key: ObjectIdentifier) -> (window: NSWindow, state: DryRunDisplayState) {
        if let existing = windows[key] {
            existing.window.setFrame(screen.frame, display: false)
            return existing
        }
        let state = DryRunDisplayState()
        let hosting = NSHostingView(rootView: DryRunCanvasView(state: state))
        let win = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.level = .statusBar
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        win.contentView = hosting
        let created = (window: win, state: state)
        windows[key] = created
        let numbers = Set(windows.values.map(\.window.windowNumber).filter { $0 > 0 })
        onWindowNumbersChanged?(numbers)
        return created
    }
}

private struct DryRunCanvasView: View {
    @ObservedObject var state: DryRunDisplayState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear

            Canvas { context, _ in
                guard state.beacons.count >= 2 else { return }
                var path = Path()
                path.move(to: state.beacons[0].localPoint)
                for b in state.beacons.dropFirst() {
                    path.addLine(to: b.localPoint)
                }
                context.stroke(
                    path,
                    with: .color(LyreTheme.accent.opacity(0.45)),
                    style: StrokeStyle(lineWidth: 1.75, dash: [6, 5])
                )
            }

            ForEach(state.beacons) { beacon in
                DryRunBeaconView(beacon: beacon)
            }

            if let text = state.bannerText {
                HStack(spacing: 8) {
                    LyreMascotView(state: state.bannerIsIssue ? .snag : .replaying, size: 16)
                    Text(text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    (state.bannerIsIssue ? LyreTheme.amber : Color.black).opacity(0.84),
                    in: Capsule()
                )
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.top, 46)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private struct DryRunBeaconView: View {
    let beacon: DryRunBeacon
    @State private var pulse = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if beacon.isCurrent {
                Circle()
                    .stroke(LyreTheme.accent.opacity(0.55), lineWidth: 2.5)
                    .frame(width: pulse ? 64 : 28, height: pulse ? 64 : 28)
                    .opacity(pulse ? 0 : 0.9)
                    .position(beacon.localPoint)
            }

            Circle()
                .fill(LyreTheme.accent.opacity(beacon.isCurrent ? 0.95 : 0.55))
                .frame(width: 24, height: 24)
                .overlay(
                    Text("\(beacon.stepNumber)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                )
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.85), lineWidth: beacon.isCurrent ? 2 : 1)
                )
                .position(beacon.localPoint)

            if beacon.isCurrent {
                Text(beacon.tier.map { "\($0): \(beacon.label)" } ?? beacon.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .offset(x: max(12, beacon.localPoint.x + 18), y: max(12, beacon.localPoint.y - 12))
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.7).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}
