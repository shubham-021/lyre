import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

let lyreEventTag: Int64 = 0x4C59_5245

let knownApps: [(label: String, bundleID: String)] = [
    ("Raycast", "com.raycast.macos"),
    ("Spotlight", "com.apple.Spotlight"),
    ("Alfred", "com.runningwithcrayons.Alfred"),
    ("Discord", "com.hnc.Discord"),
    ("Zen", "app.zen-browser.zen"),
    ("Finder", "com.apple.finder"),
]

// MARK: - Helpers

func printUsage() {
    print("""
    Lyre Spike 1 — macOS 26.6.2 TCC, Raycast Overlay & Typing Probe

    Commands:
      status
          Print TCC permission states, secure input, running target apps, and Raycast window visibility.

      raycast-check
          Compare CGWindowList vs AXUIElement window detection for Raycast/Spotlight/Discord/Zen/Finder.

      tap-test <listenOnly|defaultTap> <seconds> [--location session|hid] [--prompt-input-monitoring]
          Observe mouseDown, keyDown, and flagsChanged events. Logs hit-tested PID vs frontmostApplication PID.

      raycast-cmd-space <hid|combined|private> [--location hid|session] [--force] [--close-after]
          Test synthetic Cmd+Space opening Raycast with pre-flight already-open guard.

      typing-test <text> <delayMs> [--wait-ms 2000]
          Emit paced Unicode keyboard events (translating \\n -> Return, \\t -> Tab). Never touches clipboard.

      ax-timeout-test <bundleID>
          Read kAXTitleAttribute & focused UI element with 0.75s AX messaging timeout.
    """)
}

func stringAttr(_ element: AXUIElement, _ attr: String) -> String? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
    guard err == .success, let str = value as? String else { return nil }
    return str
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
    case .notificationAlreadyRegistered: return "notificationAlreadyRegistered(-25209)"
    case .notificationNotRegistered: return "notificationNotRegistered(-25210)"
    case .apiDisabled: return "apiDisabled(-25211)"
    case .noValue: return "noValue(-25212)"
    case .parameterizedAttributeUnsupported: return "parameterizedAttributeUnsupported(-25213)"
    case .notEnoughPrecision: return "notEnoughPrecision(-25214)"
    @unknown default: return "unknown(\(err.rawValue))"
    }
}

func pidInfo(_ pid: pid_t) -> String {
    if let app = NSRunningApplication(processIdentifier: pid) {
        let name = app.localizedName ?? "?"
        let bundle = app.bundleIdentifier ?? "?"
        return "pid=\(pid) (\(name) / \(bundle))"
    }
    return "pid=\(pid) (unknown)"
}

struct WindowSnapshot {
    let ownerPID: pid_t
    let ownerName: String
    let windowNumber: Int
    let layer: Int
    let alpha: Double
    let bounds: CGRect
    let cgName: String?
    let isOnScreen: Bool
}

func onScreenWindows() -> [WindowSnapshot] {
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
        let windowNumber = dict[kCGWindowNumber as String] as? Int ?? -1
        let alpha = dict[kCGWindowAlpha as String] as? Double ?? 1.0
        let cgName = dict[kCGWindowName as String] as? String
        let onScreen = dict[kCGWindowIsOnscreen as String] as? Bool ?? true
        return WindowSnapshot(
            ownerPID: pid,
            ownerName: ownerName,
            windowNumber: windowNumber,
            layer: layer,
            alpha: alpha,
            bounds: rect,
            cgName: cgName,
            isOnScreen: onScreen
        )
    }
}

func detectVisibleRaycastWindows() -> [WindowSnapshot] {
    let raycastPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos").map(\.processIdentifier))
    guard !raycastPIDs.isEmpty else { return [] }
    // Exclude tiny menu bar icon / status item windows (typically height <= 40 or width <= 80).
    return onScreenWindows().filter { win in
        raycastPIDs.contains(win.ownerPID)
            && win.alpha > 0.05
            && win.bounds.width >= 200
            && win.bounds.height >= 40
    }
}

func axWindowsSummary(for pid: pid_t) -> String {
    let appAX = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(appAX, 0.75)
    var rawWindows: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &rawWindows)
    guard err == .success, let windows = rawWindows as? [AXUIElement] else {
        return "AXWindows error=\(axErrorName(err))"
    }
    if windows.isEmpty { return "AXWindows=0" }
    let items = windows.map { win -> String in
        AXUIElementSetMessagingTimeout(win, 0.75)
        let role = stringAttr(win, kAXRoleAttribute) ?? "nil"
        let subrole = stringAttr(win, kAXSubroleAttribute) ?? "nil"
        let title = stringAttr(win, kAXTitleAttribute) ?? "nil"
        return "{role=\(role), subrole=\(subrole), title=\(title.debugDescription)}"
    }
    return "AXWindows=\(windows.count) [\(items.joined(separator: ", "))]"
}

func focusedElementSummary() -> String {
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, 0.75)
    var rawEl: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &rawEl)
    guard err == .success, let rawEl else {
        return "focused=error(\(axErrorName(err)))"
    }
    let el = rawEl as! AXUIElement
    AXUIElementSetMessagingTimeout(el, 0.75)
    var pid: pid_t = 0
    let pidErr = AXUIElementGetPid(el, &pid)
    let role = stringAttr(el, kAXRoleAttribute) ?? "nil"
    let desc = stringAttr(el, kAXDescriptionAttribute) ?? "nil"
    let pidStr = pidErr == .success ? pidInfo(pid) : "pidErr=\(axErrorName(pidErr))"
    return "focused={\(pidStr), role=\(role), desc=\(desc.debugDescription)}"
}

func hitTestSummary(at point: CGPoint) -> String {
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, 0.5)
    var el: AXUIElement?
    let axErr = AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &el)
    let axPart: String
    if axErr == .success, let el {
        AXUIElementSetMessagingTimeout(el, 0.5)
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        let role = stringAttr(el, kAXRoleAttribute) ?? "nil"
        let title = stringAttr(el, kAXTitleAttribute) ?? "nil"
        let desc = stringAttr(el, kAXDescriptionAttribute) ?? "nil"
        axPart = "AX={\(pidInfo(pid)), role=\(role), title=\(title.debugDescription), desc=\(desc.debugDescription)}"
    } else {
        axPart = "AX=error(\(axErrorName(axErr)))"
    }

    let topWin = onScreenWindows().first { win in
        win.alpha > 0.05 && win.bounds.contains(point)
    }
    let cgPart: String
    if let w = topWin {
        cgPart = "CGTopWin={\(pidInfo(w.ownerPID)), layer=\(w.layer), bounds=\(Int(w.bounds.origin.x)),\(Int(w.bounds.origin.y)) \(Int(w.bounds.width))x\(Int(w.bounds.height)), cgName=\(w.cgName?.debugDescription ?? "nil")}"
    } else {
        cgPart = "CGTopWin=none"
    }

    return "\(axPart) | \(cgPart)"
}

func parseBundleIDsForZenDiscovery() -> [String] {
    var result: [String] = []
    for app in NSWorkspace.shared.runningApplications {
        let name = (app.localizedName ?? "").lowercased()
        let bundle = (app.bundleIdentifier ?? "").lowercased()
        if name.contains("zen") || bundle.contains("zen") {
            if let bid = app.bundleIdentifier { result.append(bid) }
        }
    }
    return Array(Set(result))
}

func emitUnicodeChar(_ scalar: String, delayMs: UInt32, source: CGEventSource?) {
    let utf16 = Array(scalar.utf16)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
    else { return }
    down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
    up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
    down.setIntegerValueField(.eventSourceUserData, value: lyreEventTag)
    up.setIntegerValueField(.eventSourceUserData, value: lyreEventTag)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    if delayMs > 0 {
        usleep(delayMs * 1000)
    }
}

func emitVirtualKey(_ keyCode: CGKeyCode, flags: CGEventFlags = [], source: CGEventSource?, location: CGEventTapLocation = .cghidEventTap, holdMs: UInt32 = 12) {
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
    else { return }
    down.flags = flags
    up.flags = flags
    down.setIntegerValueField(.eventSourceUserData, value: lyreEventTag)
    up.setIntegerValueField(.eventSourceUserData, value: lyreEventTag)
    down.post(tap: location)
    if holdMs > 0 { usleep(holdMs * 1000) }
    up.post(tap: location)
}

// MARK: - Commands

func cmdStatus() {
    print("=== TCC & Input Status ===")
    print("AXIsProcessTrusted:          \(AXIsProcessTrusted())")
    print("CGPreflightListenEventAccess:\(CGPreflightListenEventAccess())")
    print("CGPreflightPostEventAccess:  \(CGPreflightPostEventAccess())")
    print("CGPreflightScreenCapture:    \(CGPreflightScreenCaptureAccess())")
    print("IsSecureEventInputEnabled:   \(IsSecureEventInputEnabled())")

    if let fm = NSWorkspace.shared.frontmostApplication {
        print("FrontmostApp:                \(pidInfo(fm.processIdentifier))")
    } else {
        print("FrontmostApp:                none")
    }
    print("AX Focused Element:          \(focusedElementSummary())")

    print("\n=== Target Apps ===")
    for (label, bid) in knownApps {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        if matches.isEmpty {
            print("  \(label) (\(bid)): not running")
        } else {
            for m in matches {
                print("  \(label) (\(bid)): running pid=\(m.processIdentifier) active=\(m.isActive) hidden=\(m.isHidden)")
            }
        }
    }
    let zenMatches = parseBundleIDsForZenDiscovery()
    if !zenMatches.isEmpty {
        print("  Discovered Zen bundle IDs: \(zenMatches.joined(separator: ", "))")
    }

    print("\n=== Raycast Overlay Probe ===")
    let visible = detectVisibleRaycastWindows()
    print("Visible Raycast main windows (>=200x40, alpha>0.05): \(visible.count)")
    for w in visible {
        print("  win#\(w.windowNumber) layer=\(w.layer) alpha=\(w.alpha) bounds=\(Int(w.bounds.origin.x)),\(Int(w.bounds.origin.y)) \(Int(w.bounds.width))x\(Int(w.bounds.height)) cgName=\(w.cgName?.debugDescription ?? "nil")")
    }
}

func cmdRaycastCheck() {
    print("=== CGWindowList + AXWindow Check ===")
    print("ScreenRecordingPreflight: \(CGPreflightScreenCaptureAccess())")
    print("FrontmostApp: \(NSWorkspace.shared.frontmostApplication.map { pidInfo($0.processIdentifier) } ?? "none")")
    print("AX Focused:   \(focusedElementSummary())")

    let allWins = onScreenWindows()
    let interestingBids = Set(knownApps.map(\.bundleID) + parseBundleIDsForZenDiscovery())

    for app in NSWorkspace.shared.runningApplications {
        guard let bid = app.bundleIdentifier, interestingBids.contains(bid) else { continue }
        let wins = allWins.filter { $0.ownerPID == app.processIdentifier }
        print("\n[\(app.localizedName ?? "?")] \(bid) pid=\(app.processIdentifier) isActive=\(app.isActive)")
        print("  AX: \(axWindowsSummary(for: app.processIdentifier))")
        print("  CG on-screen windows (\(wins.count)):")
        for w in wins {
            print("    win#\(w.windowNumber) layer=\(w.layer) alpha=\(String(format: "%.2f", w.alpha)) bounds=(\(Int(w.bounds.origin.x)),\(Int(w.bounds.origin.y)) \(Int(w.bounds.width))x\(Int(w.bounds.height))) cgName=\(w.cgName?.debugDescription ?? "nil")")
        }
    }
}

final class TapState: @unchecked Sendable {
    var tap: CFMachPort?
    var mouseEvents = 0
    var keyEvents = 0
    var flagEvents = 0
    var disabledTimeouts = 0
    var disabledUser = 0
    var sawSelfTagged = 0
    let startTime = Date()
}

func cmdTapTest(args: [String]) {
    guard args.count >= 2, let duration = Double(args[1]) else {
        print("Usage: spike1 tap-test <listenOnly|defaultTap> <seconds> [--location session|hid] [--prompt-input-monitoring]")
        exit(2)
    }
    let optionStr = args[0]
    let options: CGEventTapOptions
    switch optionStr {
    case "defaultTap": options = .defaultTap
    case "listenOnly": options = .listenOnly
    default:
        print("Error: unknown tap option '\(optionStr)'. Use exactly 'defaultTap' or 'listenOnly'.")
        exit(2)
    }
    var location: CGEventTapLocation = .cgSessionEventTap
    var shouldPromptIM = false

    var i = 2
    while i < args.count {
        if args[i] == "--location", i + 1 < args.count {
            location = args[i + 1] == "hid" ? .cghidEventTap : .cgSessionEventTap
            i += 2
        } else if args[i] == "--prompt-input-monitoring" {
            shouldPromptIM = true
            i += 1
        } else {
            i += 1
        }
    }

    if shouldPromptIM {
        print("Calling CGRequestListenEventAccess() -> \(CGRequestListenEventAccess())")
    }

    let mask: CGEventMask =
        (1 << CGEventType.leftMouseDown.rawValue) |
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.keyDown.rawValue) |
        (1 << CGEventType.flagsChanged.rawValue)

    print("Creating CGEventTap: option=\(optionStr), location=\(location == .cghidEventTap ? "hid" : "session"), duration=\(duration)s")
    print("Pre-flight: AX=\(AXIsProcessTrusted()) ListenEvent=\(CGPreflightListenEventAccess()) PostEvent=\(CGPreflightPostEventAccess())")

    let state = TapState()
    let userInfo = Unmanaged.passUnretained(state).toOpaque()

    let callback: CGEventTapCallBack = { _, type, event, refcon in
        guard let refcon else { return Unmanaged.passUnretained(event) }
        let s = Unmanaged<TapState>.fromOpaque(refcon).takeUnretainedValue()
        let elapsed = String(format: "%6.2fs", Date().timeIntervalSince(s.startTime))

        if type == .tapDisabledByTimeout {
            s.disabledTimeouts += 1
            print("[\(elapsed)] TAP DISABLED BY TIMEOUT -> re-enabling")
            if let tap = s.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByUserInput {
            s.disabledUser += 1
            print("[\(elapsed)] TAP DISABLED BY USER INPUT -> re-enabling")
            if let tap = s.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        let tag = event.getIntegerValueField(.eventSourceUserData)
        if tag == lyreEventTag {
            s.sawSelfTagged += 1
            print("[\(elapsed)] SELF-TAGGED event ignored (type=\(type.rawValue))")
            return Unmanaged.passUnretained(event)
        }

        let frontmost = NSWorkspace.shared.frontmostApplication.map { pidInfo($0.processIdentifier) } ?? "none"
        switch type {
        case .leftMouseDown, .rightMouseDown:
            s.mouseEvents += 1
            let pt = event.location
            let btn = type == .leftMouseDown ? "LClick" : "RClick"
            print("[\(elapsed)] \(btn) at (\(Int(pt.x)),\(Int(pt.y))) | frontmost=\(frontmost) | \(hitTestSummary(at: pt))")
        case .keyDown:
            s.keyEvents += 1
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags.rawValue
            print("[\(elapsed)] KeyDown kc=\(kc) flags=0x\(String(flags, radix: 16)) secureInput=\(IsSecureEventInputEnabled()) | frontmost=\(frontmost) | \(focusedElementSummary())")
        case .flagsChanged:
            s.flagEvents += 1
            let flags = event.flags.rawValue
            print("[\(elapsed)] FlagsChanged flags=0x\(String(flags, radix: 16))")
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    guard let tap = CGEvent.tapCreate(
        tap: location,
        place: .headInsertEventTap,
        options: options,
        eventsOfInterest: mask,
        callback: callback,
        userInfo: userInfo
    ) else {
        print("RESULT: CGEvent.tapCreate returned NIL (permission denied or unsupported placement).")
        exit(1)
    }

    state.tap = tap
    let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    print("RESULT: CGEvent.tapCreate SUCCEEDED. Listening for \(duration)s...")
    fflush(stdout)

    CFRunLoopRunInMode(.defaultMode, duration, false)
    CGEvent.tapEnable(tap: tap, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)

    print("\n=== Tap Summary ===")
    print("mouseEvents=\(state.mouseEvents) keyEvents=\(state.keyEvents) flagEvents=\(state.flagEvents) selfTagged=\(state.sawSelfTagged) timeouts=\(state.disabledTimeouts) userDisabled=\(state.disabledUser)")
}

func cmdRaycastCmdSpace(args: [String]) {
    guard let sourceName = args.first else {
        print("Usage: spike1 raycast-cmd-space <hid|combined|private> [--location hid|session] [--force] [--close-after]")
        exit(2)
    }
    var location: CGEventTapLocation = .cghidEventTap
    var force = false
    var closeAfter = false
    var i = 1
    while i < args.count {
        if args[i] == "--location", i + 1 < args.count {
            location = args[i + 1] == "session" ? .cgSessionEventTap : .cghidEventTap
            i += 2
        } else if args[i] == "--force" {
            force = true
            i += 1
        } else if args[i] == "--close-after" {
            closeAfter = true
            i += 1
        } else {
            i += 1
        }
    }

    let sourceState: CGEventSourceStateID
    switch sourceName {
    case "hid": sourceState = .hidSystemState
    case "combined": sourceState = .combinedSessionState
    case "private": sourceState = .privateState
    default:
        print("Unknown source state: \(sourceName). Use hid|combined|private.")
        exit(2)
    }

    let raycastRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos").isEmpty
    print("Pre-flight: Raycast running=\(raycastRunning), PostEvent=\(CGPreflightPostEventAccess()), AX=\(AXIsProcessTrusted())")

    let alreadyVisible = detectVisibleRaycastWindows()
    if !alreadyVisible.isEmpty && !force {
        print("PRE-FLIGHT ABORT: Raycast is already open (\(alreadyVisible.count) visible window(s)). Close it and try again (or pass --force).")
        exit(3)
    }

    let beforeFrontmost = NSWorkspace.shared.frontmostApplication.map { pidInfo($0.processIdentifier) } ?? "none"
    let beforeFocused = focusedElementSummary()
    print("Before: frontmost=\(beforeFrontmost) | \(beforeFocused)")

    let source = CGEventSource(stateID: sourceState)
    print("Posting synthetic Cmd+Space (kc=49, .maskCommand) via source=\(sourceName), location=\(location == .cghidEventTap ? "hid" : "session")...")
    let t0 = Date()
    emitVirtualKey(49, flags: .maskCommand, source: source, location: location, holdMs: 25)

    var openedAtMs: Int?
    var firstWinDesc = ""
    while Date().timeIntervalSince(t0) < 1.5 {
        let wins = detectVisibleRaycastWindows()
        if let first = wins.first {
            openedAtMs = Int(Date().timeIntervalSince(t0) * 1000)
            firstWinDesc = "win#\(first.windowNumber) layer=\(first.layer) bounds=(\(Int(first.bounds.origin.x)),\(Int(first.bounds.origin.y)) \(Int(first.bounds.width))x\(Int(first.bounds.height)))"
            break
        }
        usleep(20_000)
    }

    let afterFrontmost = NSWorkspace.shared.frontmostApplication.map { pidInfo($0.processIdentifier) } ?? "none"
    let afterFocused = focusedElementSummary()

    if let ms = openedAtMs {
        print("RESULT: OPENED in \(ms)ms -> \(firstWinDesc)")
    } else {
        print("RESULT: DID NOT OPEN within 1500ms")
    }
    print("After:  frontmost=\(afterFrontmost) | \(afterFocused)")

    if closeAfter && openedAtMs != nil {
        usleep(250_000)
        print("Closing with synthetic Esc (kc=53)...")
        emitVirtualKey(53, flags: [], source: source, location: location, holdMs: 15)
        usleep(250_000)
        print("Post-close visible Raycast windows: \(detectVisibleRaycastWindows().count)")
    }
}

func cmdTypingTest(args: [String]) {
    guard args.count >= 2, let delayMs = UInt32(args[1]) else {
        print("Usage: spike1 typing-test <text> <delayMs> [--wait-ms 2000]")
        exit(2)
    }
    let rawText = args[0]
        .replacingOccurrences(of: "\\n", with: "\n")
        .replacingOccurrences(of: "\\t", with: "\t")
    var waitMs: UInt32 = 2000
    if args.count >= 4, args[2] == "--wait-ms", let w = UInt32(args[3]) {
        waitMs = w
    }
    print("Waiting \(waitMs)ms before typing \(rawText.count) chars at \(delayMs)ms/char (Unicode events, clipboard untouched)...")
    fflush(stdout)
    usleep(waitMs * 1000)

    let source = CGEventSource(stateID: .hidSystemState)
    let t0 = Date()
    var unicodeCount = 0
    var keyCount = 0
    for ch in rawText {
        if ch == "\n" {
            emitVirtualKey(36, source: source, holdMs: 8)
            keyCount += 1
            if delayMs > 0 { usleep(delayMs * 1000) }
        } else if ch == "\t" {
            emitVirtualKey(48, source: source, holdMs: 8)
            keyCount += 1
            if delayMs > 0 { usleep(delayMs * 1000) }
        } else {
            emitUnicodeChar(String(ch), delayMs: delayMs, source: source)
            unicodeCount += 1
        }
    }
    let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
    print("DONE: unicodeEvents=\(unicodeCount) specialKeys=\(keyCount) elapsed=\(elapsedMs)ms")
}

func cmdAXTimeoutTest(args: [String]) {
    guard let bid = args.first else {
        print("Usage: spike1 ax-timeout-test <bundleID>")
        exit(2)
    }
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
    guard let app = apps.first else {
        print("App not running: \(bid)")
        exit(1)
    }
    let t0 = Date()
    let summary = axWindowsSummary(for: app.processIdentifier)
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    print("\(pidInfo(app.processIdentifier)) | \(ms)ms | \(summary)")
    print("AX Focused: \(focusedElementSummary())")
}

// MARK: - Entry Point

let cliArgs = Array(CommandLine.arguments.dropFirst())
guard let command = cliArgs.first else {
    printUsage()
    exit(0)
}
let rest = Array(cliArgs.dropFirst())

switch command {
case "status":
    cmdStatus()
case "raycast-check":
    cmdRaycastCheck()
case "tap-test":
    cmdTapTest(args: rest)
case "raycast-cmd-space":
    cmdRaycastCmdSpace(args: rest)
case "typing-test":
    cmdTypingTest(args: rest)
case "ax-timeout-test":
    cmdAXTimeoutTest(args: rest)
case "-h", "--help", "help":
    printUsage()
default:
    print("Unknown command: \(command)\n")
    printUsage()
    exit(2)
}
