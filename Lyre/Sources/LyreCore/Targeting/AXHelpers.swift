import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct OnScreenWindowInfo: Sendable, Equatable {
    public let ownerPID: pid_t
    public let ownerName: String
    public let windowNumber: Int
    public let layer: Int
    public let alpha: Double
    public let bounds: CGRect

    public init(ownerPID: pid_t, ownerName: String, windowNumber: Int, layer: Int, alpha: Double, bounds: CGRect) {
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.windowNumber = windowNumber
        self.layer = layer
        self.alpha = alpha
        self.bounds = bounds
    }
}

public enum AXHelpers {
    public static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return (err, value)
    }

    public static func setTimeout(_ element: AXUIElement, seconds: Float = LyreConstants.defaultAXMessagingTimeoutSeconds) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    public static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        let (err, val) = copyAttribute(element, attribute)
        guard err == .success, let s = val as? String, !s.isEmpty else { return nil }
        return s
    }

    public static func intAttribute(_ element: AXUIElement, _ attribute: String) -> Int? {
        let (err, val) = copyAttribute(element, attribute)
        guard err == .success else { return nil }
        if let i = val as? Int { return i }
        if let n = val as? NSNumber { return n.intValue }
        return nil
    }

    /// Parses `kAXValueAttribute` into a Bool only for true boolean/0/1 values (Electron checkboxes can return "").
    public static func strictBooleanValue(from raw: Any?) -> Bool? {
        guard let raw else { return nil }
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber {
            let objCType = String(cString: n.objCType)
            if objCType == "c" || objCType == "B" { return n.boolValue }
            if n.intValue == 0 { return false }
            if n.intValue == 1 { return true }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return nil
    }

    public static func booleanValueAttribute(_ element: AXUIElement) -> Bool? {
        let (err, val) = copyAttribute(element, kAXValueAttribute)
        guard err == .success else { return nil }
        return strictBooleanValue(from: val)
    }

    public static func actionNames(_ element: AXUIElement) -> [String] {
        var raw: CFArray?
        guard AXUIElementCopyActionNames(element, &raw) == .success, let arr = raw as? [String] else {
            return []
        }
        return arr
    }

    public static func children(_ element: AXUIElement) -> [AXUIElement] {
        let (err, val) = copyAttribute(element, kAXChildrenAttribute)
        guard err == .success, let arr = val as? [AXUIElement] else { return [] }
        return arr
    }

    public static func parent(_ element: AXUIElement) -> AXUIElement? {
        let (err, val) = copyAttribute(element, kAXParentAttribute)
        guard err == .success, let raw = val else { return nil }
        return (raw as! AXUIElement)
    }

    public static func frame(_ element: AXUIElement) -> CGRect? {
        let (pErr, pVal) = copyAttribute(element, kAXPositionAttribute)
        let (sErr, sVal) = copyAttribute(element, kAXSizeAttribute)
        guard pErr == .success, sErr == .success, let pRaw = pVal, let sRaw = sVal else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        let pOK = AXValueGetValue(pRaw as! AXValue, .cgPoint, &pt)
        let sOK = AXValueGetValue(sRaw as! AXValue, .cgSize, &sz)
        guard pOK, sOK else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    /// Strict exact `bundleIdentifier` lookup (avoids matching Zen/AutoFill helper processes).
    public static func primaryRunningApp(bundleID: String) -> NSRunningApplication? {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return matches.first { $0.activationPolicy == .regular } ?? matches.first
    }

    /// Filters strictly to `role == "AXWindow"` because Finder's Desktop appears as `AXScrollArea`.
    public static func axWindows(for pid: pid_t) -> [AXUIElement] {
        let appAX = AXUIElementCreateApplication(pid)
        setTimeout(appAX)
        let (err, val) = copyAttribute(appAX, kAXWindowsAttribute)
        guard err == .success, let raw = val as? [AXUIElement] else { return [] }
        return raw.filter { win in
            setTimeout(win, seconds: 0.4)
            return stringAttribute(win, kAXRoleAttribute) == "AXWindow"
        }
    }

    public static func onScreenWindows() -> [OnScreenWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { dict in
            guard let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = dict[kCGWindowLayer as String] as? Int,
                  let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { return nil }
            let ownerName = dict[kCGWindowOwnerName as String] as? String ?? "?"
            let winNum = dict[kCGWindowNumber as String] as? Int ?? -1
            let alpha = dict[kCGWindowAlpha as String] as? Double ?? 1.0
            return OnScreenWindowInfo(
                ownerPID: pid,
                ownerName: ownerName,
                windowNumber: winNum,
                layer: layer,
                alpha: alpha,
                bounds: rect
            )
        }
    }

    public static func visibleOverlayWindows(bundleID: String) -> [OnScreenWindowInfo] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        guard !pids.isEmpty else { return [] }
        return onScreenWindows().filter { win in
            pids.contains(win.ownerPID)
                && win.alpha > 0.05
                && win.bounds.width >= 200
                && win.bounds.height >= 40
        }
    }

    public static func isOverlayVisible(bundleID: String) -> Bool {
        !visibleOverlayWindows(bundleID: bundleID).isEmpty
    }

    public static func topVisibleKnownOverlay() -> (bundleID: String, appName: String, pid: pid_t, bounds: CGRect)? {
        let windows = onScreenWindows()
        for win in windows where win.alpha > 0.05 && win.bounds.width >= 200 && win.bounds.height >= 40 {
            if let app = NSRunningApplication(processIdentifier: win.ownerPID),
               let bid = app.bundleIdentifier,
               LyreConstants.knownOverlayBundleIDs.contains(bid) {
                return (bid, app.localizedName ?? bid, win.ownerPID, win.bounds)
            }
        }
        return nil
    }

    public static func findMenuItem(appAX: AXUIElement, path: [String]) -> AXUIElement? {
        guard !path.isEmpty else { return nil }
        let (err, rawBar) = copyAttribute(appAX, kAXMenuBarAttribute)
        guard err == .success, let rawBar else { return nil }
        var container = rawBar as! AXUIElement
        for (idx, part) in path.enumerated() {
            setTimeout(container, seconds: 0.4)
            let items = children(container)
            guard let match = items.first(where: {
                (stringAttribute($0, kAXTitleAttribute) ?? "").caseInsensitiveCompare(part) == .orderedSame
            }) else {
                return nil
            }
            if idx == path.count - 1 { return match }
            guard let submenu = children(match).first else { return nil }
            container = submenu
        }
        return nil
    }

    public static func menuPathIfMenuItem(_ element: AXUIElement) -> [String]? {
        guard stringAttribute(element, kAXRoleAttribute) == "AXMenuItem" else { return nil }
        var parts: [String] = []
        var current: AXUIElement? = element
        var sawMenuBar = false
        for _ in 0..<12 {
            guard let el = current else { break }
            setTimeout(el, seconds: 0.3)
            let role = stringAttribute(el, kAXRoleAttribute) ?? ""
            if role == "AXMenuBar" {
                sawMenuBar = true
                break
            }
            if role == "AXMenuItem" || role == "AXMenuBarItem",
               let title = stringAttribute(el, kAXTitleAttribute) {
                parts.append(title)
            }
            current = parent(el)
        }
        guard sawMenuBar, !parts.isEmpty else { return nil }
        return parts.reversed()
    }

    public static func menuBarShortcuts(for pid: pid_t) -> [(title: String, cmdChar: String, modifiers: [KeyModifier])] {
        let appAX = AXUIElementCreateApplication(pid)
        setTimeout(appAX, seconds: 0.5)
        let (err, rawBar) = copyAttribute(appAX, kAXMenuBarAttribute)
        guard err == .success, let rawBar else { return [] }
        var result: [(String, String, [KeyModifier])] = []
        let bar = rawBar as! AXUIElement

        func walkMenu(_ container: AXUIElement, prefix: String, depth: Int) {
            guard depth < 4 else { return }
            setTimeout(container, seconds: 0.3)
            for item in children(container) {
                let title = stringAttribute(item, kAXTitleAttribute) ?? ""
                let fullTitle = prefix.isEmpty ? title : "\(prefix) → \(title)"
                if let cmd = stringAttribute(item, kAXMenuItemCmdCharAttribute), !cmd.isEmpty {
                    let rawMods = intAttribute(item, kAXMenuItemCmdModifiersAttribute) ?? 0
                    var mods: [KeyModifier] = []
                    // Carbon kMenuNoCommandModifier = 0x08 (bit 3)
                    if (rawMods & 0x08) == 0 { mods.append(.command) }
                    if (rawMods & 0x01) != 0 { mods.append(.shift) }
                    if (rawMods & 0x02) != 0 { mods.append(.option) }
                    if (rawMods & 0x04) != 0 { mods.append(.control) }
                    result.append((fullTitle, cmd.uppercased(), mods))
                }
                if let sub = children(item).first, stringAttribute(sub, kAXRoleAttribute) == "AXMenu" {
                    walkMenu(sub, prefix: fullTitle, depth: depth + 1)
                }
            }
        }

        walkMenu(bar, prefix: "", depth: 0)
        return result
    }

    public static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        let (err, val) = copyAttribute(element, attribute)
        guard err == .success else { return nil }
        return strictBooleanValue(from: val)
    }

    /// Gecko/Zen returns `notImplemented(-25208)` on `AXEnhancedUserInterface` even when the toggle succeeds;
    /// callers must verify tree expansion rather than trusting the `AXError` return code.
    public static func setEnhancedAXState(pid: pid_t, manual: Bool?, enhanced: Bool?) {
        let appAX = AXUIElementCreateApplication(pid)
        setTimeout(appAX, seconds: 0.5)
        if let manual {
            _ = AXUIElementSetAttributeValue(appAX, "AXManualAccessibility" as CFString, manual ? kCFBooleanTrue : kCFBooleanFalse)
        }
        if let enhanced {
            _ = AXUIElementSetAttributeValue(appAX, "AXEnhancedUserInterface" as CFString, enhanced ? kCFBooleanTrue : kCFBooleanFalse)
        }
    }

    public static func looksLikeShallowTree(pid: pid_t, threshold: Int = 12) -> Bool {
        guard let win = axWindows(for: pid).first else { return false }
        var queue: [AXUIElement] = [win]
        var count = 0
        var i = 0
        while i < queue.count && count <= threshold {
            let el = queue[i]; i += 1; count += 1
            setTimeout(el, seconds: 0.2)
            queue.append(contentsOf: children(el))
        }
        return count <= threshold
    }
}
