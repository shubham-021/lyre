import AppKit
import SwiftUI

public enum LyreTheme {
    private static func dynamicColor(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    public static let accent = dynamicColor(
        dark: NSColor(srgbRed: 0.93, green: 0.65, blue: 0.24, alpha: 1.0),
        light: NSColor(srgbRed: 0.74, green: 0.46, blue: 0.06, alpha: 1.0)
    )

    public static let amber = dynamicColor(
        dark: NSColor(srgbRed: 0.93, green: 0.65, blue: 0.24, alpha: 1.0),
        light: NSColor(srgbRed: 0.76, green: 0.47, blue: 0.08, alpha: 1.0)
    )

    public static let liveGreen = dynamicColor(
        dark: NSColor(srgbRed: 0.34, green: 0.76, blue: 0.51, alpha: 1.0),
        light: NSColor(srgbRed: 0.11, green: 0.55, blue: 0.31, alpha: 1.0)
    )

    public static let vermilion = dynamicColor(
        dark: NSColor(srgbRed: 0.91, green: 0.36, blue: 0.31, alpha: 1.0),
        light: NSColor(srgbRed: 0.79, green: 0.23, blue: 0.17, alpha: 1.0)
    )

    public static func shellTint(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.09, green: 0.10, blue: 0.12).opacity(0.72)
            : Color(red: 0.97, green: 0.97, blue: 0.98).opacity(0.68)
    }

    public static func capsuleTint(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.105, blue: 0.12).opacity(0.84)
            : Color(red: 0.98, green: 0.98, blue: 0.99).opacity(0.82)
    }

    public static func wellFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)
    }

    public static func wellStrongFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.06)
    }

    public static func rowHoverFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.06)
    }

    public static func wellBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.08)
    }

    public static func subtleBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.11)
    }

    public static func specularRim(for scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.24),
                    Color.white.opacity(0.08),
                    Color.white.opacity(0.12),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.92),
                Color.black.opacity(0.10),
                Color.black.opacity(0.15),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func keycapFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)
    }

    public static func connectorLine(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.14)
    }
}

struct LyreKeycap: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LyreTheme.keycapFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(LyreTheme.subtleBorder(for: colorScheme), lineWidth: 0.75)
            )
    }
}

struct GlassWellModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 12
    var strong: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(strong ? LyreTheme.wellStrongFill(for: colorScheme) : LyreTheme.wellFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LyreTheme.wellBorder(for: colorScheme), lineWidth: 0.75)
            )
    }
}

extension View {
    func lyreWell(cornerRadius: CGFloat = 12, strong: Bool = false) -> some View {
        modifier(GlassWellModifier(cornerRadius: cornerRadius, strong: strong))
    }
}

struct GlassCapsuleBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var material: NSVisualEffectView.Material = .hudWindow
    var tintOpacityBoost: Double = 0
    var rimColor: Color?

    var body: some View {
        ZStack {
            VisualEffectBackdrop(material: material, blendingMode: .behindWindow, state: .active)
            LyreTheme.capsuleTint(for: colorScheme)
                .opacity(min(1, 0.92 + tintOpacityBoost))
        }
        .clipShape(Capsule())
        .overlay {
            if let rimColor {
                Capsule().strokeBorder(rimColor, lineWidth: 1)
            } else {
                Capsule().strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 1)
            }
        }
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .windowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

@MainActor
enum MaskedPanelFactory {
    /// Masks the AppKit `NSVisualEffectView` itself so WindowServer clips both vibrancy
    /// and shadow to the exact rounded silhouette with no rectangular ghost corners.
    static func makeContainer<Content: View>(
        rootView: Content,
        material: NSVisualEffectView.Material,
        cornerRadius: CGFloat
    ) -> NSView {
        let visual = NSVisualEffectView()
        visual.material = material
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.maskImage = roundedMaskImage(cornerRadius: cornerRadius)
        visual.wantsLayer = true
        visual.layer?.cornerRadius = cornerRadius
        visual.layer?.masksToBounds = true

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        visual.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: visual.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
        ])
        return visual
    }

    static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 2
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}
