import AppKit
import LyreCore
import SwiftUI

/// Extracts dominant app identity from a macro and caches real macOS app icons.
@MainActor
final class AppIconProvider {
    static let shared = AppIconProvider()

    private var cache: [String: NSImage] = [:]
    private var missing: Set<String> = []

    func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] {
            return cached
        }
        if missing.contains(bundleID) {
            return nil
        }

        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let icon = running.icon {
            cache[bundleID] = icon
            return icon
        }

        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            cache[bundleID] = icon
            return icon
        }

        missing.insert(bundleID)
        return nil
    }

    static func appIdentity(for macro: LyreMacro) -> (bundleID: String?, name: String, isLocked: Bool) {
        if let bid = macro.scope.lockedBundleID {
            let name = macro.scope.lockedAppName ?? bid
            return (bid, name, true)
        }
        if let dominant = dominantApp(in: macro.steps, includeOverlays: true) {
            return (dominant.bundleID, dominant.appName, false)
        }
        return (nil, "All Apps", false)
    }

    static func dominantApp(in steps: [MacroStep], includeOverlays: Bool = false) -> (bundleID: String, appName: String)? {
        var counts: [String: (name: String, count: Int)] = [:]
        for step in steps {
            switch step.kind {
            case .click(let c):
                if !includeOverlays && c.target.isOverlay { continue }
                let cur = counts[c.target.bundleID]?.count ?? 0
                counts[c.target.bundleID] = (c.target.appName ?? c.target.bundleID, cur + 1)
            case .drag(let d):
                if !includeOverlays && d.from.isOverlay { continue }
                let cur = counts[d.from.bundleID]?.count ?? 0
                counts[d.from.bundleID] = (d.from.appName ?? d.from.bundleID, cur + 1)
            case .keyShortcut(let k):
                if let hint = k.overlayHint, includeOverlays {
                    let cur = counts[hint.expectedBundleID]?.count ?? 0
                    counts[hint.expectedBundleID] = (hint.appName, cur + 1)
                } else if let bid = k.bundleID {
                    let cur = counts[bid]?.count ?? 0
                    let name = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first?.localizedName ?? bid
                    counts[bid] = (name, cur + 1)
                }
            case .menuSelect(let m):
                let cur = counts[m.bundleID]?.count ?? 0
                counts[m.bundleID] = (m.appName ?? m.bundleID, cur + 1)
            case .openAppOrURL(let o):
                if let bid = o.bundleID {
                    let cur = counts[bid]?.count ?? 0
                    counts[bid] = (o.displayName, cur + 1)
                }
            case .waitForApp(let w):
                let cur = counts[w.bundleID]?.count ?? 0
                counts[w.bundleID] = (w.appName ?? w.bundleID, cur + 1)
            case .waitForOverlay(let w):
                if includeOverlays {
                    let cur = counts[w.bundleID]?.count ?? 0
                    counts[w.bundleID] = (w.appName ?? w.bundleID, cur + 1)
                }
            default:
                break
            }
        }
        guard let top = counts.max(by: { $0.value.count < $1.value.count }) else { return nil }
        return (top.key, top.value.name)
    }

    static func stepBundleInfo(for step: MacroStep) -> (bundleID: String, appName: String?)? {
        switch step.kind {
        case .click(let c):
            return (c.target.bundleID, c.target.appName)
        case .drag(let d):
            return (d.from.bundleID, d.from.appName)
        case .scroll(let s):
            if let t = s.target { return (t.bundleID, t.appName) }
            return nil
        case .menuSelect(let m):
            return (m.bundleID, m.appName)
        case .keyShortcut(let k):
            if let hint = k.overlayHint { return (hint.expectedBundleID, hint.appName) }
            if let bid = k.bundleID { return (bid, nil) }
            return nil
        case .textBlock(let t):
            if let bid = t.bundleID { return (bid, nil) }
            return nil
        case .openAppOrURL(let o):
            if let bid = o.bundleID { return (bid, o.displayName) }
            return nil
        case .waitForApp(let w):
            return (w.bundleID, w.appName)
        case .waitForOverlay(let w):
            return (w.bundleID, w.appName)
        case .waitForElement(let w):
            return (w.target.bundleID, w.target.appName)
        case .delay, .humanCheckpoint:
            return nil
        }
    }
}

struct AppIconView: View {
    let bundleID: String?
    var size: CGFloat = 20
    var fallbackSymbol: String = "sparkles"
    var isSystemFlow: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let bundleID, let nsImage = AppIconProvider.shared.icon(for: bundleID) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            } else if isSystemFlow {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(LyreTheme.surfaceElevated(for: colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                                .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                        )
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: size * 0.48, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: size, height: size)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(LyreTheme.surfaceElevated(for: colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                                .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                        )
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: size * 0.48, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: size, height: size)
            }
        }
    }
}
