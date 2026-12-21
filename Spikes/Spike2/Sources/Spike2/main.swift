import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let defaultBundles = [
    "com.apple.finder",
    "app.zen-browser.zen",
    "com.hnc.Discord",
    "com.raycast.macos",
]

let interactiveRoles: Set<String> = [
    "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField",
    "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox",
    "AXMenuItem", "AXTab", "AXRow", "AXDisclosureTriangle", "AXSlider",
]

// MARK: - AX Helpers

func printUsage() {
    print("""
    Lyre Spike 2+3 — AX Trees, AXManualAccessibility, Overlay Focus & Silent Mode Probe

    Commands:
      tree-probe [bundleID...]
          Walk AXWindows (role == AXWindow) with 0.5s timeout and summarize depth, roles,
          AXIdentifiers, AXPress, ScrollToVisible, and focused-element comparison.

      manual-ax-test <bundleID> [--attr manual|enhanced|both] [--reset-after]
          Measure baseline AX tree, set AXManualAccessibility / AXEnhancedUserInterface = true,
          poll warm-up at 0, 100, 250, 500, 1000, 2000ms, optionally reset to false and read back.

      raycast-focused-probe <seconds>
          Poll every 150ms (outside any CGEventTap) comparing CGWindowList overlay visibility,
          systemWide focused AX, and direct raycastAppAX focused AX while you press Cmd+Space & type.

      menubar-probe [bundleID...]
          Read kAXMenuBarAttribute (no focus steal): menus, item counts, sample paths,
          kAXMenuItemCmdChar shortcut discovery, and AXPress action availability.

      silent-press <bundleID> --menu "Menu > Item" | --match "substring"
          Invoke kAXPressAction WITHOUT activating the app (verifies frontmost app doesn't change).
          Use ONLY on harmless controls you pick (e.g. a non-destructive toggle or menu item).
    """)
}

func axErrorName(_ err: AXError) -> String {
    switch err {
    case .success: return "success"
    case .failure: return "failure(-25200)"
    case .illegalArgument: return "illegalArgument(-25201)"
    case .invalidUIElement: return "invalidUIElement(-25202)"
    case .invalidUIElementObserver: return "invalidUIElementObserver(-25203)"
    case .cannotComplete: return "cannotComplete(-25204)"
    case .attributeUnsupported: return "attributeUnsupported(-25205)"
    case .actionUnsupported: return "actionUnsupported(-25206)"
    case .notificationUnsupported: return "notificationUnsupported(-25207)"
    case .notImplemented: return "notImplemented(-25208)"
    case .apiDisabled: return "apiDisabled(-25211)"
    case .noValue: return "noValue(-25212)"
    case .parameterizedAttributeUnsupported: return "parameterizedAttributeUnsupported(-25213)"
    default: return "err(\(err.rawValue))"
    }
}

func copyAttr(_ el: AXUIElement, _ attr: String) -> (AXError, CFTypeRef?) {
    var val: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(el, attr as CFString, &val)
    return (err, val)
}

func stringAttr(_ el: AXUIElement, _ attr: String) -> String? {
    let (err, val) = copyAttr(el, attr)
    guard err == .success, let s = val as? String, !s.isEmpty else { return nil }
    return s
}

func boolAttr(_ el: AXUIElement, _ attr: String) -> (AXError, Bool?) {
    let (err, val) = copyAttr(el, attr)
    guard err == .success else { return (err, nil) }
    if let b = val as? Bool { return (.success, b) }
    if let n = val as? NSNumber { return (.success, n.boolValue) }
    return (.success, nil)
}

func intAttr(_ el: AXUIElement, _ attr: String) -> Int? {
    let (err, val) = copyAttr(el, attr)
    guard err == .success else { return nil }
    if let i = val as? Int { return i }
    if let n = val as? NSNumber { return n.intValue }
    return nil
}

func actionNames(_ el: AXUIElement) -> [String] {
    var raw: CFArray?
    guard AXUIElementCopyActionNames(el, &raw) == .success, let arr = raw as? [String] else {
        return []
    }
    return arr
}

func childElements(_ el: AXUIElement) -> [AXUIElement] {
    let (err, val) = copyAttr(el, kAXChildrenAttribute)
    guard err == .success, let arr = val as? [AXUIElement] else { return [] }
    return arr
}

func appElement(for bundleID: String) -> (NSRunningApplication, AXUIElement)? {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    guard let app = apps.first else { return nil }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.5)
    return (app, ax)
}

func focusedSummary(on root: AXUIElement, label: String) -> String {
    AXUIElementSetMessagingTimeout(root, 0.4)
    let (err, val) = copyAttr(root, kAXFocusedUIElementAttribute)
    guard err == .success, let raw = val else {
        return "\(label)=err(\(axErrorName(err)))"
    }
    let el = raw as! AXUIElement
    AXUIElementSetMessagingTimeout(el, 0.4)
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    let role = stringAttr(el, kAXRoleAttribute) ?? "nil"
    let title = stringAttr(el, kAXTitleAttribute) ?? stringAttr(el, kAXDescriptionAttribute) ?? "nil"
    let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
    return "\(label)={\(name), pid=\(pid), role=\(role), label=\(title.debugDescription)}"
}

func detectVisibleOverlayBounds(for pid: pid_t) -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    for dict in list {
        guard let ownerPID = dict[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
              let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
        else { continue }
        let alpha = dict[kCGWindowAlpha as String] as? Double ?? 1.0
        if alpha > 0.05 && rect.width >= 200 && rect.height >= 40 {
            return rect
        }
    }
    return nil
}

// MARK: - Tree Walk

struct TreeStats {
    var totalNodes = 0
    var maxDepthSeen = 0
    var webAreas = 0
    var interactiveCount = 0
    var identifierCount = 0
    var pressActionCount = 0
    var scrollToVisibleCount = 0
    var scrollActionsSeen: Set<String> = []
    var roleCounts: [String: Int] = [:]
    var samples: [String] = []
    var elapsedMs = 0
    var hitCap = false
    var skippedNonWindows: [String] = []
    var axWindowsFound = 0
}

func walkAppAX(_ appAX: AXUIElement, maxNodes: Int = 1200, maxDepth: Int = 14) -> TreeStats {
    let t0 = Date()
    var stats = TreeStats()
    let (err, rawWins) = copyAttr(appAX, kAXWindowsAttribute)
    guard err == .success, let wins = rawWins as? [AXUIElement] else {
        stats.elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
        return stats
    }

    var queue: [(AXUIElement, Int)] = []
    for w in wins {
        AXUIElementSetMessagingTimeout(w, 0.3)
        let role = stringAttr(w, kAXRoleAttribute) ?? "nil"
        if role == "AXWindow" {
            stats.axWindowsFound += 1
            queue.append((w, 0))
        } else {
            let title = stringAttr(w, kAXTitleAttribute) ?? "nil"
            stats.skippedNonWindows.append("\(role)(title=\(title))")
        }
    }

    var idx = 0
    while idx < queue.count {
        if stats.totalNodes >= maxNodes {
            stats.hitCap = true
            break
        }
        let (el, depth) = queue[idx]
        idx += 1
        AXUIElementSetMessagingTimeout(el, 0.25)

        stats.totalNodes += 1
        if depth > stats.maxDepthSeen { stats.maxDepthSeen = depth }

        let role = stringAttr(el, kAXRoleAttribute) ?? "unknown"
        stats.roleCounts[role, default: 0] += 1
        if role == "AXWebArea" { stats.webAreas += 1 }
        if interactiveRoles.contains(role) { stats.interactiveCount += 1 }

        let identifier = stringAttr(el, kAXIdentifierAttribute)
        if identifier != nil { stats.identifierCount += 1 }

        let actions = actionNames(el)
        if actions.contains(kAXPressAction) { stats.pressActionCount += 1 }
        let scrollActs = actions.filter { $0.lowercased().contains("scroll") }
        if !scrollActs.isEmpty {
            stats.scrollToVisibleCount += 1
            for a in scrollActs { stats.scrollActionsSeen.insert(a) }
        }

        if stats.samples.count < 6 && interactiveRoles.contains(role) {
            let t = stringAttr(el, kAXTitleAttribute)
            let d = stringAttr(el, kAXDescriptionAttribute)
            if t != nil || d != nil || identifier != nil {
                stats.samples.append("d=\(depth) \(role) title=\(t?.debugDescription ?? "nil") desc=\(d?.debugDescription ?? "nil") id=\(identifier?.debugDescription ?? "nil") actions=\(actions)")
            }
        }

        if depth < maxDepth {
            for c in childElements(el) {
                queue.append((c, depth + 1))
            }
        }
    }

    stats.elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
    return stats
}

func printStats(_ s: TreeStats, prefix: String = "  ") {
    let topRoles = s.roleCounts.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key):\($0.value)" }.joined(separator: ", ")
    print("\(prefix)windows(AXWindow)=\(s.axWindowsFound) skipped=\(s.skippedNonWindows)")
    print("\(prefix)nodes=\(s.totalNodes)\(s.hitCap ? " (CAP)" : "") maxDepth=\(s.maxDepthSeen) webAreas=\(s.webAreas) interactive=\(s.interactiveCount) withID=\(s.identifierCount) AXPress=\(s.pressActionCount) scrollAct=\(s.scrollToVisibleCount) \(s.scrollActionsSeen.sorted()) elapsed=\(s.elapsedMs)ms")
    print("\(prefix)topRoles=[\(topRoles)]")
}

// MARK: - Commands

func cmdTreeProbe(bundles: [String]) {
    let targets = bundles.isEmpty ? defaultBundles : bundles
    print("AXIsProcessTrusted=\(AXIsProcessTrusted()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
    let sys = AXUIElementCreateSystemWide()
    print(focusedSummary(on: sys, label: "systemWide.focused"))

    for bid in targets {
        guard let (app, ax) = appElement(for: bid) else {
            print("\n[\(bid)] not running")
            continue
        }
        print("\n[\(app.localizedName ?? "?")] \(bid) pid=\(app.processIdentifier) active=\(app.isActive)")
        print("  " + focusedSummary(on: ax, label: "appAX.focused"))
        let (mErr, mVal) = boolAttr(ax, "AXManualAccessibility")
        let (eErr, eVal) = boolAttr(ax, "AXEnhancedUserInterface")
        print("  AXManualAccessibility=\(mVal.map(String.init) ?? axErrorName(mErr)) | AXEnhancedUserInterface=\(eVal.map(String.init) ?? axErrorName(eErr))")
        let stats = walkAppAX(ax)
        printStats(stats)
        if !stats.samples.isEmpty {
            print("  samples:")
            for line in stats.samples { print("    - \(line)") }
        }
    }
}

func cmdManualAXTest(args: [String]) {
    guard let bid = args.first else {
        print("Usage: spike2 manual-ax-test <bundleID> [--attr manual|enhanced|both] [--reset-after]")
        exit(2)
    }
    var attrs: [String] = ["AXManualAccessibility"]
    var resetAfter = false
    var i = 1
    while i < args.count {
        if args[i] == "--attr", i + 1 < args.count {
            switch args[i + 1] {
            case "manual": attrs = ["AXManualAccessibility"]
            case "enhanced": attrs = ["AXEnhancedUserInterface"]
            case "both": attrs = ["AXManualAccessibility", "AXEnhancedUserInterface"]
            default:
                print("Unknown --attr value: \(args[i + 1]). Use manual|enhanced|both.")
                exit(2)
            }
            i += 2
        } else if args[i] == "--reset-after" {
            resetAfter = true
            i += 1
        } else {
            i += 1
        }
    }

    guard let (app, ax) = appElement(for: bid) else {
        print("App not running: \(bid)")
        exit(1)
    }
    print("Testing \(app.localizedName ?? "?") (\(bid), pid=\(app.processIdentifier)) attrs=\(attrs) resetAfter=\(resetAfter)")
    for a in attrs {
        let (err, val) = boolAttr(ax, a)
        print("  Before \(a): \(val.map(String.init) ?? axErrorName(err))")
    }
    print("Baseline:")
    printStats(walkAppAX(ax))

    for a in attrs {
        let setErr = AXUIElementSetAttributeValue(ax, a as CFString, kCFBooleanTrue)
        print("Set \(a)=true -> \(axErrorName(setErr))")
    }

    let checkpointsMs: [UInt32] = [0, 100, 150, 250, 500, 1000] // cumulative: 0, 100, 250, 500, 1000, 2000ms
    var totalWait: UInt32 = 0
    for delta in checkpointsMs {
        if delta > 0 { usleep(delta * 1000) }
        totalWait += delta
        let s = walkAppAX(ax)
        print("t+\(totalWait)ms: nodes=\(s.totalNodes)\(s.hitCap ? "(CAP)" : "") depth=\(s.maxDepthSeen) webAreas=\(s.webAreas) interactive=\(s.interactiveCount) withID=\(s.identifierCount) AXPress=\(s.pressActionCount) scrollAct=\(s.scrollToVisibleCount) walk=\(s.elapsedMs)ms")
    }

    if resetAfter {
        print("Resetting to false...")
        for a in attrs {
            let err = AXUIElementSetAttributeValue(ax, a as CFString, kCFBooleanFalse)
            let (rErr, rVal) = boolAttr(ax, a)
            print("  Set \(a)=false -> \(axErrorName(err)) | readBack=\(rVal.map(String.init) ?? axErrorName(rErr))")
        }
        usleep(300_000)
        print("After reset (+300ms):")
        printStats(walkAppAX(ax))
    }
}

func cmdRaycastFocusedProbe(args: [String]) {
    let seconds = args.first.flatMap(Double.init) ?? 12.0
    guard let (rayApp, rayAX) = appElement(for: "com.raycast.macos") else {
        print("Raycast is not running.")
        exit(1)
    }
    let sys = AXUIElementCreateSystemWide()
    print("Polling for \(seconds)s every 150ms (outside CGEventTap). Open Raycast with Cmd+Space and type WITHOUT clicking!")
    fflush(stdout)

    let t0 = Date()
    var lastLine = ""
    while Date().timeIntervalSince(t0) < seconds {
        let elapsed = String(format: "%5.2fs", Date().timeIntervalSince(t0))
        let cgRect = detectVisibleOverlayBounds(for: rayApp.processIdentifier)
        let cgStr = cgRect.map { "OPEN(\(Int($0.width))x\(Int($0.height)))" } ?? "closed"
        let sysF = focusedSummary(on: sys, label: "sys")
        let rayF = focusedSummary(on: rayAX, label: "ray")
        let fm = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
        let line = "CG=\(cgStr) | fm=\(fm) | \(sysF) | \(rayF)"
        if line != lastLine {
            print("[\(elapsed)] \(line)")
            fflush(stdout)
            lastLine = line
        }
        usleep(150_000)
    }
    print("Done.")
}

func cmdMenuBarProbe(bundles: [String]) {
    let targets = bundles.isEmpty ? defaultBundles : bundles
    for bid in targets {
        guard let (app, ax) = appElement(for: bid) else {
            print("\n[\(bid)] not running")
            continue
        }
        print("\n[\(app.localizedName ?? "?")] \(bid) pid=\(app.processIdentifier)")
        let (err, rawBar) = copyAttr(ax, kAXMenuBarAttribute)
        guard err == .success, let rawBar else {
            print("  AXMenuBar error=\(axErrorName(err))")
            continue
        }
        let bar = rawBar as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, 0.5)
        let topMenus = childElements(bar)
        print("  Top menus (\(topMenus.count)):")
        var totalItems = 0
        var withShortcut = 0
        var pressable = 0
        var samples: [String] = []
        for menuItem in topMenus {
            AXUIElementSetMessagingTimeout(menuItem, 0.3)
            let menuTitle = stringAttr(menuItem, kAXTitleAttribute) ?? "(unnamed)"
            let subChildren = childElements(menuItem)
            var count = 0
            if let menu = subChildren.first {
                let items = childElements(menu)
                for item in items {
                    let title = stringAttr(item, kAXTitleAttribute)
                    if let title, !title.isEmpty {
                        count += 1
                        totalItems += 1
                        let cmd = stringAttr(item, kAXMenuItemCmdCharAttribute)
                        if cmd != nil { withShortcut += 1 }
                        let acts = actionNames(item)
                        if acts.contains(kAXPressAction) { pressable += 1 }
                        if samples.count < 5 && menuTitle != "Apple" {
                            let mods = intAttr(item, kAXMenuItemCmdModifiersAttribute) ?? 0
                            let sc = cmd.map { " [cmdChar=\($0), mods=\(mods)]" } ?? ""
                            samples.append("\(menuTitle) > \(title)\(sc) press=\(acts.contains(kAXPressAction))")
                        }
                    }
                }
            }
            print("    - \(menuTitle) (\(count) items)")
        }
        print("  Summary: totalItems=\(totalItems) withCmdChar=\(withShortcut) AXPress=\(pressable)")
        if !samples.isEmpty {
            print("  Sample paths:")
            for s in samples { print("    • \(s)") }
        }
    }
}

func findMenuElement(appAX: AXUIElement, path: [String]) -> AXUIElement? {
    let (err, rawBar) = copyAttr(appAX, kAXMenuBarAttribute)
    guard err == .success, let rawBar else { return nil }
    var currentContainer = rawBar as! AXUIElement
    for (idx, part) in path.enumerated() {
        let candidates = childElements(currentContainer)
        guard let match = candidates.first(where: {
            (stringAttr($0, kAXTitleAttribute) ?? "").caseInsensitiveCompare(part) == .orderedSame
        }) else {
            return nil
        }
        if idx == path.count - 1 { return match }
        guard let submenu = childElements(match).first else { return nil }
        currentContainer = submenu
    }
    return nil
}

func findFirstMatchingElement(appAX: AXUIElement, substring: String, maxNodes: Int = 1500) -> AXUIElement? {
    let (err, rawWins) = copyAttr(appAX, kAXWindowsAttribute)
    guard err == .success, let wins = rawWins as? [AXUIElement] else { return nil }
    var queue: [AXUIElement] = wins.filter { stringAttr($0, kAXRoleAttribute) == "AXWindow" }
    var seen = 0
    var i = 0
    while i < queue.count && seen < maxNodes {
        let el = queue[i]; i += 1; seen += 1
        AXUIElementSetMessagingTimeout(el, 0.25)
        let title = stringAttr(el, kAXTitleAttribute) ?? ""
        let desc = stringAttr(el, kAXDescriptionAttribute) ?? ""
        if title.localizedCaseInsensitiveContains(substring) || desc.localizedCaseInsensitiveContains(substring) {
            if actionNames(el).contains(kAXPressAction) { return el }
        }
        queue.append(contentsOf: childElements(el))
    }
    return nil
}

func cmdSilentPress(args: [String]) {
    guard args.count >= 3 else {
        print("Usage: spike2 silent-press <bundleID> --menu \"Menu > Item\" | --match \"substring\"")
        exit(2)
    }
    let bid = args[0]
    let mode = args[1]
    let targetStr = args[2]

    guard let (app, ax) = appElement(for: bid) else {
        print("App not running: \(bid)")
        exit(1)
    }

    let beforeFM = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
    let el: AXUIElement?
    if mode == "--menu" {
        let path = targetStr.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }
        el = findMenuElement(appAX: ax, path: path)
    } else if mode == "--match" {
        el = findFirstMatchingElement(appAX: ax, substring: targetStr)
    } else {
        print("Unknown mode '\(mode)'. Use --menu or --match.")
        exit(2)
    }

    guard let found = el else {
        print("Element not found for \(mode) \(targetStr.debugDescription) in \(bid)")
        exit(1)
    }

    let role = stringAttr(found, kAXRoleAttribute) ?? "nil"
    let title = stringAttr(found, kAXTitleAttribute) ?? stringAttr(found, kAXDescriptionAttribute) ?? "nil"
    let acts = actionNames(found)
    print("Found: role=\(role) title=\(title.debugDescription) actions=\(acts)")
    print("Frontmost BEFORE: \(beforeFM)")

    let pressErr = AXUIElementPerformAction(found, kAXPressAction as CFString)
    usleep(300_000)
    let afterFM = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
    print("AXUIElementPerformAction(kAXPressAction) -> \(axErrorName(pressErr))")
    print("Frontmost AFTER:  \(afterFM) (focusStolen=\(beforeFM != afterFM))")
}

// MARK: - Entry Point

let cli = Array(CommandLine.arguments.dropFirst())
guard let cmd = cli.first else {
    printUsage()
    exit(0)
}
let rest = Array(cli.dropFirst())

switch cmd {
case "tree-probe":
    cmdTreeProbe(bundles: rest)
case "manual-ax-test":
    cmdManualAXTest(args: rest)
case "raycast-focused-probe":
    cmdRaycastFocusedProbe(args: rest)
case "menubar-probe":
    cmdMenuBarProbe(bundles: rest)
case "silent-press":
    cmdSilentPress(args: rest)
case "-h", "--help", "help":
    printUsage()
default:
    print("Unknown command: \(cmd)\n")
    printUsage()
    exit(2)
}
