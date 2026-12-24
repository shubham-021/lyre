import AppKit
import SwiftUI

struct RippleItem: Identifiable {
    let id = UUID()
    let number: Int
    let label: String
    let localPoint: CGPoint
}

@MainActor
final class RippleOverlayState: ObservableObject {
    @Published var items: [RippleItem] = []
}

@MainActor
final class RippleOverlayController {
    var onWindowNumbersChanged: ((Set<Int>) -> Void)?
    private var windows: [ObjectIdentifier: (window: NSWindow, state: RippleOverlayState)] = [:]

    func showRipple(number: Int, label: String, atQuartzPoint quartzPoint: CGPoint) {
        guard let primary = NSScreen.screens.first else { return }
        // Quartz uses top-left origin on primary display; AppKit uses bottom-left.
        let appKitPoint = CGPoint(x: quartzPoint.x, y: primary.frame.maxY - quartzPoint.y)
        let targetScreen = NSScreen.screens.first { $0.frame.contains(appKitPoint) } ?? primary
        let key = ObjectIdentifier(targetScreen)

        let entry = windowEntry(for: targetScreen, key: key)
        let localPoint = CGPoint(
            x: appKitPoint.x - targetScreen.frame.minX,
            y: targetScreen.frame.maxY - appKitPoint.y
        )
        let item = RippleItem(number: number, label: label, localPoint: localPoint)
        entry.state.items.append(item)
        entry.window.orderFrontRegardless()

        let itemID = item.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1150))
            guard let self, let current = self.windows[key] else { return }
            current.state.items.removeAll { $0.id == itemID }
            if current.state.items.isEmpty {
                current.window.orderOut(nil)
            }
        }
    }

    private func windowEntry(for screen: NSScreen, key: ObjectIdentifier) -> (window: NSWindow, state: RippleOverlayState) {
        if let existing = windows[key] {
            existing.window.setFrame(screen.frame, display: false)
            return existing
        }
        let state = RippleOverlayState()
        let hosting = LyreHostingView(rootView: RippleCanvasView(state: state))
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

private struct RippleCanvasView: View {
    @ObservedObject var state: RippleOverlayState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(state.items) { item in
                SingleRippleView(item: item)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private struct SingleRippleView: View {
    let item: RippleItem
    @Environment(\.colorScheme) private var colorScheme
    @State private var expanded = false
    @State private var faded = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .stroke(LyreTheme.accent.opacity(0.35), lineWidth: 1.5)
                .frame(width: expanded ? 62 : 16, height: expanded ? 62 : 16)
                .opacity(faded ? 0 : 0.7)
                .position(item.localPoint)

            Circle()
                .stroke(LyreTheme.accent, lineWidth: 2.2)
                .frame(width: expanded ? 42 : 14, height: expanded ? 42 : 14)
                .opacity(faded ? 0 : 0.92)
                .position(item.localPoint)

            HStack(spacing: 6) {
                Text("\(item.number)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(LyreTheme.accent, in: Circle())
                Text(item.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .padding(.vertical, 4)
            .background { GlassPillChipBackground() }
            .opacity(faded ? 0 : 1)
            .offset(
                x: max(12, item.localPoint.x + 18),
                y: max(12, item.localPoint.y - (expanded ? 28 : 20))
            )
        }
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                expanded = true
            }
            withAnimation(.easeIn(duration: 0.42).delay(0.62)) {
                faded = true
            }
        }
    }
}
