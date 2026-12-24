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

    // MARK: - Direction C Spatial Minimalism Surface Tokens

    public static func canvasBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.105, green: 0.11, blue: 0.12)
            : Color(red: 0.975, green: 0.976, blue: 0.98)
    }

    public static func surfacePrimary(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.038)
            : Color.white.opacity(0.76)
    }

    public static func surfaceElevated(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.058)
            : Color.black.opacity(0.035)
    }

    public static func surfaceHover(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.05)
    }

    public static func surfaceSelected(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.105)
            : Color.black.opacity(0.072)
    }

    public static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.075)
    }

    public static func hairlineStrong(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.12)
    }

    public static func inputFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.24)
            : Color.black.opacity(0.035)
    }

    public static func shellTint(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.09, green: 0.095, blue: 0.11).opacity(0.74)
            : Color(red: 0.98, green: 0.98, blue: 0.99).opacity(0.72)
    }

    public static func capsuleTint(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.105, blue: 0.12).opacity(0.86)
            : Color(red: 0.98, green: 0.98, blue: 0.99).opacity(0.84)
    }

    public static func wellFill(for scheme: ColorScheme) -> Color {
        surfacePrimary(for: scheme)
    }

    public static func wellStrongFill(for scheme: ColorScheme) -> Color {
        surfaceElevated(for: scheme)
    }

    public static func rowHoverFill(for scheme: ColorScheme) -> Color {
        surfaceHover(for: scheme)
    }

    public static func wellBorder(for scheme: ColorScheme) -> Color {
        hairline(for: scheme)
    }

    public static func subtleBorder(for scheme: ColorScheme) -> Color {
        hairlineStrong(for: scheme)
    }

    public static func specularRim(for scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.22),
                    Color.white.opacity(0.07),
                    Color.white.opacity(0.10),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.92),
                Color.black.opacity(0.08),
                Color.black.opacity(0.12),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func keycapFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.85)
    }

    public static func connectorLine(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12)
    }
}

// MARK: - AppKit Focus Ring Suppression

/// Custom NSHostingView that clears `focusRingType` on all underlying AppKit controls
/// and hides scrollers on embedded `NSScrollView`s regardless of system scrollbar preferences.
@MainActor
final class LyreHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        super.layout()
        Self.configureControls(in: self)
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        Self.configureControls(in: subview)
    }

    static func configureControls(in view: NSView) {
        if view.focusRingType != .none {
            view.focusRingType = .none
        }
        if let scrollView = view as? NSScrollView {
            if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
            if scrollView.hasHorizontalScroller { scrollView.hasHorizontalScroller = false }
        }
        for child in view.subviews {
            configureControls(in: child)
        }
    }
}

struct NoFocusRingModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .focusable(false)
            .focusEffectDisabled(true)
            .pointingHandCursor(enabled: isEnabled)
    }
}

final class CursorTrackingNSView: NSView {
    var isCursorEnabled: Bool = true {
        didSet {
            if oldValue != isCursorEnabled {
                window?.invalidateCursorRects(for: self)
                if !isCursorEnabled && isMouseInside {
                    NSCursor.arrow.set()
                }
            }
        }
    }

    private var trackingArea: NSTrackingArea?
    private var isMouseInside = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isCursorEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        if isCursorEnabled {
            NSCursor.pointingHand.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isCursorEnabled {
            NSCursor.pointingHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        NSCursor.arrow.set()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil && isMouseInside {
            isMouseInside = false
            NSCursor.arrow.set()
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

struct CursorTrackingOverlay: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context: Context) -> CursorTrackingNSView {
        let view = CursorTrackingNSView()
        view.isCursorEnabled = isEnabled
        return view
    }

    func updateNSView(_ nsView: CursorTrackingNSView, context: Context) {
        nsView.isCursorEnabled = isEnabled
    }
}

struct LyreDropdownPillLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LyreTheme.surfaceElevated(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
        )
    }
}

enum LyreButtonTone {
    case primary(Color = LyreTheme.accent)
    case secondary
    case destructive
}

enum LyreButtonSize {
    case regular
    case small
    case mini
}

struct LyreActionButtonStyle: ButtonStyle {
    let tone: LyreButtonTone
    var size: LyreButtonSize = .regular

    func makeBody(configuration: Configuration) -> some View {
        LyreActionButtonBody(configuration: configuration, tone: tone, size: size)
    }
}

private struct LyreActionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let tone: LyreButtonTone
    let size: LyreButtonSize

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    private var hPad: CGFloat {
        switch size {
        case .regular: return 13
        case .small: return 10
        case .mini: return 8
        }
    }

    private var vPad: CGFloat {
        switch size {
        case .regular: return 6
        case .small: return 4.5
        case .mini: return 3
        }
    }

    private var radius: CGFloat {
        switch size {
        case .regular: return 8
        case .small: return 7
        case .mini: return 6
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .regular: return 12
        case .small: return 11.5
        case .mini: return 10.5
        }
    }

    private var isPrimaryOrDestructive: Bool {
        switch tone {
        case .primary, .destructive: return true
        case .secondary: return false
        }
    }

    private var foregroundColor: Color {
        switch tone {
        case .primary:
            return colorScheme == .dark ? Color(red: 0.09, green: 0.07, blue: 0.04) : .white
        case .destructive:
            return .white
        case .secondary:
            return .primary
        }
    }

    private var backgroundColor: Color {
        let pressed = configuration.isPressed && isEnabled
        switch tone {
        case .primary(let tint):
            return tint.opacity(pressed ? 0.80 : (isHovering && isEnabled ? 1.0 : 0.90))
        case .destructive:
            return LyreTheme.vermilion.opacity(pressed ? 0.80 : (isHovering && isEnabled ? 1.0 : 0.90))
        case .secondary:
            if pressed { return LyreTheme.surfaceSelected(for: colorScheme) }
            if isHovering && isEnabled { return LyreTheme.surfaceHover(for: colorScheme) }
            return LyreTheme.surfaceElevated(for: colorScheme)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .primary, .destructive:
            return Color.white.opacity(colorScheme == .dark ? 0.22 : 0.26)
        case .secondary:
            return isHovering && isEnabled
                ? LyreTheme.hairlineStrong(for: colorScheme)
                : LyreTheme.hairline(for: colorScheme)
        }
    }

    var body: some View {
        configuration.label
            .font(.system(size: fontSize, weight: isPrimaryOrDestructive ? .semibold : .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .onHover { isHovering = $0 }
            .noFocusRing()
    }
}

// MARK: - Shared Spatial Components

struct LyreKeycap: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    var prominent: Bool = false

    init(_ text: String, prominent: Bool = false) {
        self.text = text
        self.prominent = prominent
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(prominent ? LyreTheme.accent : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(prominent ? LyreTheme.accent.opacity(colorScheme == .dark ? 0.16 : 0.12) : LyreTheme.keycapFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(
                        prominent ? LyreTheme.accent.opacity(0.45) : LyreTheme.hairlineStrong(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 0.5, y: 1)
    }
}

struct LyreStatusPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: String
    let color: Color
    var showDot: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color == .secondary ? Color.secondary : color)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule()
                .fill(color.opacity(colorScheme == .dark ? 0.14 : 0.10))
        )
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(0.24), lineWidth: 0.75)
        )
    }
}

struct SpatialCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 12
    var padding: CGFloat = 14
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LyreTheme.surfacePrimary(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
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

    func lyreFloatingShell(cornerRadius: CGFloat = 18, borderColor: Color? = nil) -> some View {
        modifier(FloatingPanelShellModifier(cornerRadius: cornerRadius, borderColor: borderColor))
    }

    func noFocusRing() -> some View {
        modifier(NoFocusRingModifier())
    }

    func pointingHandCursor(enabled: Bool = true) -> some View {
        background(CursorTrackingOverlay(isEnabled: enabled))
    }
}

struct FloatingPanelShellModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 18
    var borderColor: Color? = nil

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.36)
                                : Color.white.opacity(0.38)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    if let borderColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(LyreTheme.shellTint(for: colorScheme))
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    if let borderColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 1)
                            .allowsHitTesting(false)
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

// MARK: - Crisp Frosted Capsule Surfaces (Shadow Isolated to Backdrop)

struct GlassCapsuleBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var material: NSVisualEffectView.Material = .hudWindow
    var tintOpacityBoost: Double = 0
    var rimColor: Color?
    var shadowRadius: CGFloat = 8
    var shadowY: CGFloat = 3

    var body: some View {
        ZStack {
            // Cast drop shadow strictly from an opaque-alpha backing shape behind the glass
            // so foreground icons, text, and strokes are never rasterized or blurred.
            Capsule()
                .fill(colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.75))
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16),
                    radius: shadowRadius,
                    y: shadowY
                )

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
}

struct GlassPillChipBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var tint: Color? = nil

    var body: some View {
        ZStack {
            Capsule()
                .fill(colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.75))
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.16),
                    radius: 8,
                    y: 3
                )

            ZStack {
                VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                (tint ?? LyreTheme.capsuleTint(for: colorScheme)).opacity(tint == nil ? 0.90 : 0.28)
            }
            .clipShape(Capsule())
            .overlay {
                Capsule().strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 0.75)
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

private final class PanelShadowView: NSView {
    private let cornerRadius: CGFloat
    private let shadowInset: CGFloat
    private let shadowLayer = CALayer()
    private let cutoutMask = CAShapeLayer()

    init(cornerRadius: CGFloat, shadowInset: CGFloat) {
        self.cornerRadius = cornerRadius
        self.shadowInset = shadowInset
        super.init(frame: .zero)
        wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowRadius = 14
        shadowLayer.shadowOffset = CGSize(width: 0, height: -5)
        cutoutMask.fillRule = .evenOdd
        cutoutMask.fillColor = NSColor.black.cgColor
        layer?.addSublayer(shadowLayer)
        layer?.mask = cutoutMask
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    override func layout() {
        super.layout()
        updateScale()
        shadowLayer.frame = bounds
        let cardRect = bounds.insetBy(dx: shadowInset, dy: shadowInset)
        guard cardRect.width > 0, cardRect.height > 0 else { return }

        let radius = min(cornerRadius, min(cardRect.width, cardRect.height) * 0.5)
        shadowLayer.shadowPath = CGPath(
            roundedRect: cardRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        // Mask out the glass interior so shadow never tints translucent Liquid Glass,
        // overlapping by 1pt under the rounded card edge to prevent anti-aliased seams.
        let holeRect = cardRect.insetBy(dx: 1, dy: 1)
        let holeRadius = max(0, radius - 1)
        let cutout = CGMutablePath()
        cutout.addRect(bounds)
        cutout.addPath(CGPath(roundedRect: holeRect, cornerWidth: holeRadius, cornerHeight: holeRadius, transform: nil))
        cutoutMask.frame = bounds
        cutoutMask.path = cutout
    }

    private func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        shadowLayer.shadowOpacity = isDark ? 0.44 : 0.20
    }

    private func updateScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        shadowLayer.contentsScale = scale
        cutoutMask.contentsScale = scale
    }
}

private final class MaskedPanelContainerView: NSView {
    private let shadowInset: CGFloat

    init(shadowInset: CGFloat) {
        self.shadowInset = shadowInset
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let cardRect = bounds.insetBy(dx: shadowInset, dy: shadowInset)
        guard cardRect.contains(local) else { return nil }
        return super.hitTest(point)
    }
}

@MainActor
enum MaskedPanelFactory {
    /// Transparent margin reserved outside borderless floating cards so custom curved shadows render
    /// cleanly with `panel.hasShadow = false`, preventing macOS Tahoe's thin rectangular window outline.
    static let shadowInset: CGFloat = 32

    /// Uses native `NSGlassEffectView` on macOS 26+ and masked `NSVisualEffectView` on macOS 14-15
    /// inside an inset shadow container so borderless floating panels have zero rectangular edge artifacts.
    static func makeContainer<Content: View>(
        rootView: Content,
        material: NSVisualEffectView.Material,
        cornerRadius: CGFloat
    ) -> NSView {
        let hosting = LyreHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.cornerRadius = cornerRadius
        hosting.layer?.masksToBounds = true

        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = hosting
            surface = glass
        } else {
            let visual = NSVisualEffectView()
            visual.material = material
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.maskImage = roundedMaskImage(cornerRadius: cornerRadius)
            visual.wantsLayer = true
            visual.layer?.cornerRadius = cornerRadius
            visual.layer?.masksToBounds = true

            visual.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: visual.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
            ])
            surface = visual
        }

        let container = MaskedPanelContainerView(shadowInset: shadowInset)
        let shadowView = PanelShadowView(cornerRadius: cornerRadius, shadowInset: shadowInset)
        shadowView.translatesAutoresizingMaskIntoConstraints = false
        surface.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(shadowView)
        container.addSubview(surface)

        NSLayoutConstraint.activate([
            shadowView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            shadowView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            shadowView.topAnchor.constraint(equalTo: container.topAnchor),
            shadowView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            surface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: shadowInset),
            surface.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -shadowInset),
            surface.topAnchor.constraint(equalTo: container.topAnchor, constant: shadowInset),
            surface.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -shadowInset),
        ])

        return container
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
