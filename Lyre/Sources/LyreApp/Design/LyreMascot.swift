import AppKit
import SwiftUI

enum MascotState: Equatable {
    case idle
    case watching
    case replaying
    case paused
    case snag

    var accentColor: Color {
        switch self {
        case .idle: return LyreTheme.accent
        case .watching: return LyreTheme.accent
        case .replaying: return LyreTheme.accent
        case .paused: return LyreTheme.amber
        case .snag: return LyreTheme.vermilion
        }
    }
}

enum LyreMenuBarIcon {
    @MainActor
    static func image(for state: MascotState) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { rect in
            let w = rect.width
            let h = rect.height

            let frame = NSBezierPath()
            frame.lineWidth = 1.6
            frame.lineCapStyle = .round
            frame.lineJoinStyle = .round

            frame.move(to: NSPoint(x: w * 0.24, y: h * 0.16))
            frame.curve(
                to: NSPoint(x: w * 0.28, y: h * 0.66),
                controlPoint1: NSPoint(x: w * 0.11, y: h * 0.36),
                controlPoint2: NSPoint(x: w * 0.16, y: h * 0.58)
            )
            frame.curve(
                to: NSPoint(x: w * 0.72, y: h * 0.66),
                controlPoint1: NSPoint(x: w * 0.38, y: h * 0.77),
                controlPoint2: NSPoint(x: w * 0.62, y: h * 0.77)
            )
            frame.curve(
                to: NSPoint(x: w * 0.76, y: h * 0.16),
                controlPoint1: NSPoint(x: w * 0.84, y: h * 0.58),
                controlPoint2: NSPoint(x: w * 0.89, y: h * 0.36)
            )

            let yoke = NSBezierPath()
            yoke.lineWidth = 1.4
            yoke.lineCapStyle = .round
            yoke.move(to: NSPoint(x: w * 0.20, y: h * 0.24))
            yoke.line(to: NSPoint(x: w * 0.80, y: h * 0.24))

            let base = NSBezierPath(roundedRect: NSRect(x: w * 0.35, y: h * 0.71, width: w * 0.30, height: h * 0.15), xRadius: 1.4, yRadius: 1.4)

            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()
            frame.stroke()
            yoke.stroke()
            base.fill()

            let stringXs: [CGFloat] = [0.39, 0.50, 0.61]
            for (idx, frac) in stringXs.enumerated() {
                let s = NSBezierPath()
                s.lineWidth = (state == .watching || state == .replaying) && idx == 1 ? 1.35 : 0.95
                s.lineCapStyle = .round
                let x = w * frac
                s.move(to: NSPoint(x: x, y: h * 0.25))
                if state == .watching {
                    let sway: CGFloat = idx.isMultiple(of: 2) ? 0.9 : -0.9
                    s.curve(
                        to: NSPoint(x: x, y: h * 0.71),
                        controlPoint1: NSPoint(x: x + sway, y: h * 0.40),
                        controlPoint2: NSPoint(x: x - sway, y: h * 0.56)
                    )
                } else {
                    s.line(to: NSPoint(x: x, y: h * 0.71))
                }
                s.stroke()
            }

            if state == .watching || state == .paused || state == .snag {
                let dot = NSBezierPath(ovalIn: NSRect(x: w * 0.72, y: h * 0.72, width: 4.5, height: 4.5))
                dot.fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct LyreMascotView: View {
    var state: MascotState
    var size: CGFloat = 28

    var body: some View {
        if state == .watching || state == .replaying {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                drawMascot(phase: timeline.date.timeIntervalSinceReferenceDate)
            }
            .frame(width: size, height: size)
        } else {
            drawMascot(phase: 0)
                .frame(width: size, height: size)
        }
    }

    private func drawMascot(phase: TimeInterval) -> some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let s = min(w, h)
            let ox = (w - s) * 0.5
            let oy = (h - s) * 0.5
            let shakeX: CGFloat = state == .snag ? s * 0.03 : 0

            func pt(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint {
                CGPoint(x: ox + s * fx + shakeX, y: oy + s * fy)
            }

            if state == .watching {
                let pulse = (sin(phase * 3.8) + 1.0) * 0.5
                let inset = s * (0.04 + (1.0 - pulse) * 0.05)
                let ring = Path(ellipseIn: CGRect(x: ox + inset, y: oy + inset, width: s - inset * 2, height: s - inset * 2))
                context.stroke(ring, with: .color(LyreTheme.accent.opacity(0.18 + pulse * 0.22)), lineWidth: max(1, s * 0.05))
            }

            var frame = Path()
            frame.move(to: pt(0.24, 0.16))
            frame.addCurve(to: pt(0.28, 0.67), control1: pt(0.10, 0.36), control2: pt(0.15, 0.59))
            frame.addCurve(to: pt(0.72, 0.67), control1: pt(0.38, 0.78), control2: pt(0.62, 0.78))
            frame.addCurve(to: pt(0.76, 0.16), control1: pt(0.85, 0.59), control2: pt(0.90, 0.36))

            var yoke = Path()
            yoke.move(to: pt(0.19, 0.24))
            yoke.addLine(to: pt(0.81, 0.24))

            let baseRect = CGRect(x: ox + s * 0.34 + shakeX, y: oy + s * 0.72, width: s * 0.32, height: s * 0.14)
            let base = Path(roundedRect: baseRect, cornerRadius: s * 0.05)

            let strokeColor: Color = state == .snag ? LyreTheme.vermilion : (state == .paused ? LyreTheme.amber : (state == .idle ? Color.primary.opacity(0.88) : LyreTheme.accent))
            let strokeWidth = max(1.4, s * 0.075)
            context.stroke(frame, with: .color(strokeColor), style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
            context.stroke(yoke, with: .color(strokeColor.opacity(0.95)), style: StrokeStyle(lineWidth: max(1.2, s * 0.06), lineCap: .round))
            context.fill(base, with: .color(strokeColor))

            let stringFracs: [CGFloat] = [0.39, 0.50, 0.61]
            for (idx, frac) in stringFracs.enumerated() {
                var line = Path()
                let x = ox + s * frac + shakeX
                let yTop = oy + s * 0.25
                let yBot = oy + s * 0.72
                line.move(to: CGPoint(x: x, y: yTop))

                let color: Color
                let width: CGFloat
                switch state {
                case .watching:
                    let amp = s * 0.032 * CGFloat(sin(phase * 9.0 + Double(idx) * 1.4))
                    line.addCurve(
                        to: CGPoint(x: x, y: yBot),
                        control1: CGPoint(x: x + amp, y: yTop + (yBot - yTop) * 0.33),
                        control2: CGPoint(x: x - amp, y: yTop + (yBot - yTop) * 0.66)
                    )
                    color = LyreTheme.accent.opacity(0.9)
                    width = max(1.0, s * 0.042)
                case .replaying:
                    let sweep = sin(phase * 8.0 - Double(idx) * 1.05)
                    let active = max(0, sweep)
                    line.addLine(to: CGPoint(x: x, y: yBot))
                    color = LyreTheme.accent.opacity(0.45 + active * 0.55)
                    width = max(1.0, s * (0.038 + CGFloat(active) * 0.024))
                case .paused:
                    line.addLine(to: CGPoint(x: x, y: yBot))
                    color = LyreTheme.amber.opacity(0.65)
                    width = max(1.0, s * 0.038)
                case .snag:
                    line.addLine(to: CGPoint(x: x, y: yBot))
                    color = LyreTheme.vermilion.opacity(0.7)
                    width = max(1.0, s * 0.038)
                case .idle:
                    line.addLine(to: CGPoint(x: x, y: yBot))
                    color = idx == 1 ? LyreTheme.accent : Color.primary.opacity(0.62)
                    width = max(1.0, s * (idx == 1 ? 0.046 : 0.036))
                }
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }

            if state == .paused {
                let badge = Path(ellipseIn: CGRect(x: ox + s * 0.68, y: oy + s * 0.68, width: s * 0.24, height: s * 0.24))
                context.fill(badge, with: .color(LyreTheme.amber))
            }
        }
    }
}
