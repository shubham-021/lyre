import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

let lyreEventTag: Int64 = 0x4C59_5245

let relevantModMask: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]

func printUsage() {
    print("""
    Lyre Spike 4 — Kill Switch, Self-Tag Round-Trip, Modifier-Bleed & Discord Deep AX Probe

    Commands:
      kill-switch-test [seconds] [--tap listenOnly|defaultTap] [--simulate-stall]
          Dedicated high-priority thread CGEventTap watches for double-Esc (<=450ms) or Ctrl+Opt+Cmd+.
          Interrupts a harmless simulated loop, measures abort latency, and prints simulated stuck-input flush.
          Pass --simulate-stall to sleep 500ms on the first non-Esc key to test .tapDisabledByTimeout recovery.

      modifier-bleed-test [seconds]
          Hold any modifier (Cmd/Opt/Ctrl/Shift) and release it. Polls CGEventSource.flagsState(.hidSystemState)
          every 10ms to verify clean modifier-release wait guard behavior.

      self-tag-test
          Posts 1 harmless tagged mouseMoved at the current cursor point and verifies the CGEventTap sees
          eventSourceUserData == 0x4C595245 (LYRE) and ignores it.

      discord-deep-probe [--enable-manual] [--reset-after]
          Walks Discord (com.hnc.Discord) up to maxDepth=60, maxNodes=2500. Shows where interactive elements
          actually sit in depth, and inspects AXCheckBox "Mute" (kAXValueAttribute + breadcrumb path).
    """)
}

// MARK: - Helpers

func axErrorName(_ err: AXError) -> String {
    switch err {
    case .success: return "success"
    case .failure: return "failure(-25200)"
    case .illegalArgument: return "illegalArgument(-25201)"
    case .invalidUIElement: return "invalidUIElement(-25202)"
    case .cannotComplete: return "cannotComplete(-25204)"
    case .attributeUnsupported: return "attributeUnsupported(-25205)"
    case .notImplemented: return "notImplemented(-25208)"
    case .apiDisabled: return "apiDisabled(-25211)"
    case .noValue: return "noValue(-25212)"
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

func childElements(_ el: AXUIElement) -> [AXUIElement] {
    let (err, val) = copyAttr(el, kAXChildrenAttribute)
    guard err == .success, let arr = val as? [AXUIElement] else { return [] }
    return arr
}

func actionNames(_ el: AXUIElement) -> [String] {
    var raw: CFArray?
    guard AXUIElementCopyActionNames(el, &raw) == .success, let arr = raw as? [String] else {
        return []
    }
    return arr
}

func modSummary(_ flags: CGEventFlags) -> String {
    var parts: [String] = []
    if flags.contains(.maskControl) { parts.append("Ctrl") }
    if flags.contains(.maskAlternate) { parts.append("Opt") }
    if flags.contains(.maskShift) { parts.append("Shift") }
    if flags.contains(.maskCommand) { parts.append("Cmd") }
    return parts.isEmpty ? "CLEAN(none)" : parts.joined(separator: "+")
}

// MARK: - Kill Switch Test

final class SharedKillState: @unchecked Sendable {
    private let lock = NSLock()
    var tap: CFMachPort?
    var lastEscTime: TimeInterval?
    var abortReason: String?
    var abortTimestamp: TimeInterval?
    var finished = false
    var tapCreated = false
    var timeouts = 0
    var userDisabled = 0
    var didSimulateStall = false
    var simulateStall = false
    var runLoop: CFRunLoop?
    var heldKeysLedger: [CGKeyCode] = [56, 58] // simulated held Shift + Option
    var heldMouseLedger: [String] = ["left"]

    func withLock<R>(_ body: (SharedKillState) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(self)
    }
}

func cmdKillSwitchTest(args: [String]) {
    var parsedDuration: Double = 15.0
    var parsedTapOption: CGEventTapOptions = .listenOnly
    var parsedSimulateStall = false

    var i = 0
    while i < args.count {
        if args[i] == "--tap", i + 1 < args.count {
            switch args[i + 1] {
            case "listenOnly": parsedTapOption = .listenOnly
            case "defaultTap": parsedTapOption = .defaultTap
            default:
                print("Unknown --tap value '\(args[i + 1])'. Use listenOnly|defaultTap.")
                exit(2)
            }
            i += 2
        } else if args[i] == "--simulate-stall" {
            parsedSimulateStall = true
            i += 1
        } else if let d = Double(args[i]) {
            parsedDuration = d
            i += 1
        } else {
            i += 1
        }
    }

    let duration = parsedDuration
    let tapOption = parsedTapOption
    let simulateStall = parsedSimulateStall

    let shared = SharedKillState()
    shared.withLock { $0.simulateStall = simulateStall }

    let readySem = DispatchSemaphore(value: 0)

    let tapThread = Thread {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(shared).toOpaque()

        let cb: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let box = Unmanaged<SharedKillState>.fromOpaque(refcon).takeUnretainedValue()

            if type == .tapDisabledByTimeout {
                let tap = box.withLock { state -> CFMachPort? in
                    state.timeouts += 1
                    return state.tap
                }
                print("[SafetyThread] TAP DISABLED BY TIMEOUT -> auto re-enabling")
                fflush(stdout)
                if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type == .tapDisabledByUserInput {
                let tap = box.withLock { state -> CFMachPort? in
                    state.userDisabled += 1
                    return state.tap
                }
                print("[SafetyThread] TAP DISABLED BY USER INPUT -> auto re-enabling")
                fflush(stdout)
                if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown else { return Unmanaged.passUnretained(event) }
            if event.getIntegerValueField(.eventSourceUserData) == lyreEventTag {
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return Unmanaged.passUnretained(event)
            }

            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags.intersection(relevantModMask)
            let now = CFAbsoluteTimeGetCurrent()

            let shouldStall = box.withLock { state -> Bool in
                if state.simulateStall && !state.didSimulateStall && kc != 53 {
                    state.didSimulateStall = true
                    return true
                }
                return false
            }
            if shouldStall {
                print("[SafetyThread] Simulating 500ms callback stall...")
                fflush(stdout)
                usleep(500_000)
            }

            if kc == 47 && flags == [.maskControl, .maskAlternate, .maskCommand] {
                let rl = box.withLock { state -> CFRunLoop? in
                    state.abortReason = "Ctrl+Opt+Cmd+."
                    state.abortTimestamp = now
                    return state.runLoop
                }
                if let rl { CFRunLoopStop(rl) }
                return Unmanaged.passUnretained(event)
            }

            if kc == 53 && flags.isEmpty {
                let triggeredRL = box.withLock { state -> CFRunLoop? in
                    if let prev = state.lastEscTime, now - prev <= 0.45 {
                        state.abortReason = "double-Esc (\(Int((now - prev) * 1000))ms apart)"
                        state.abortTimestamp = now
                        return state.runLoop
                    }
                    state.lastEscTime = now
                    return nil
                }
                if let rl = triggeredRL {
                    CFRunLoopStop(rl)
                } else {
                    print("[SafetyThread] Esc #1 seen (press Esc again within 450ms to abort)")
                    fflush(stdout)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: tapOption,
            eventsOfInterest: mask,
            callback: cb,
            userInfo: refcon
        ) else {
            print("Failed to create CGEventTap.")
            readySem.signal()
            return
        }

        let rl = CFRunLoopGetCurrent()
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(rl, src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        shared.withLock {
            $0.tap = tap
            $0.runLoop = rl
            $0.tapCreated = true
        }
        readySem.signal()

        CFRunLoopRunInMode(.defaultMode, duration, false)
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(rl, src, .commonModes)
        shared.withLock { $0.finished = true }
    }

    tapThread.name = "LyreSafetyMonitorSpike"
    tapThread.start()
    readySem.wait()

    guard shared.withLock({ $0.tapCreated }) else { exit(1) }

    print("Running harmless simulated playback loop for up to \(Int(duration))s (NO real clicks/keys emitted).")
    print("Test abort with: double-Esc (within 450ms) OR Ctrl+Opt+Cmd+.")
    if simulateStall { print("Stall simulation ON: press any normal key first to see timeout handling.") }
    fflush(stdout)

    var tick = 0
    while true {
        let (reason, abortTs, finished, timeouts, userDisabled, keys, mice) = shared.withLock {
            ($0.abortReason, $0.abortTimestamp, $0.finished, $0.timeouts, $0.userDisabled, $0.heldKeysLedger, $0.heldMouseLedger)
        }
        if let reason, let abortTs {
            let latencyMs = (CFAbsoluteTimeGetCurrent() - abortTs) * 1000.0
            print("\nABORTED by \(reason) | latency=\(String(format: "%.2f", latencyMs))ms | loopTick=\(tick)")
            print("Simulated stuck-input flush: keyUp=\(keys), mouseUp=\(mice)")
            print("Tap recoveries: timeouts=\(timeouts) userDisabled=\(userDisabled)")
            return
        }
        if finished {
            print("\nCompleted \(Int(duration))s with NO abort triggered. Tap recoveries: timeouts=\(timeouts) userDisabled=\(userDisabled)")
            return
        }
        tick += 1
        if tick % 10 == 0 {
            print("[Loop] tick=\(tick) alive...")
            fflush(stdout)
        }
        usleep(100_000)
    }
}

// MARK: - Modifier-Bleed Test

func cmdModifierBleedTest(args: [String]) {
    let seconds = args.first.flatMap(Double.init) ?? 10.0
    print("Hold down any modifier (e.g. Opt+Shift or Cmd), then release. Polling every 10ms for \(Int(seconds))s...")
    fflush(stdout)

    let t0 = Date()
    var lastState = ""
    var releaseStart: Date?

    while Date().timeIntervalSince(t0) < seconds {
        let flags = CGEventSource.flagsState(.hidSystemState).intersection(relevantModMask)
        let s = modSummary(flags)
        if s != lastState {
            let elapsed = String(format: "%5.2fs", Date().timeIntervalSince(t0))
            if s == "CLEAN(none)" {
                if let rs = releaseStart {
                    let settleMs = Int(Date().timeIntervalSince(rs) * 1000)
                    print("[\(elapsed)] \(s)  (cleared \(settleMs)ms after last change)")
                } else {
                    print("[\(elapsed)] \(s)")
                }
                releaseStart = nil
            } else {
                releaseStart = Date()
                print("[\(elapsed)] HELD: \(s) (raw=0x\(String(flags.rawValue, radix: 16)))")
            }
            fflush(stdout)
            lastState = s
        }
        usleep(10_000)
    }
    print("Done.")
}

// MARK: - Self-Tag Round-Trip Test

final class TagState: @unchecked Sendable {
    let lock = OSAllocatedUnfairLock(initialState: (sawTagged: 0, sawUntagged: 0))
}

func cmdSelfTagTest() {
    let box = TagState()
    let ready = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)

    let t = Thread {
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
        let refcon = Unmanaged.passUnretained(box).toOpaque()
        let cb: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon, type == .mouseMoved else { return Unmanaged.passUnretained(event) }
            let state = Unmanaged<TagState>.fromOpaque(refcon).takeUnretainedValue()
            let tag = event.getIntegerValueField(.eventSourceUserData)
            state.lock.withLock {
                if tag == lyreEventTag { $0.sawTagged += 1 }
                else { $0.sawUntagged += 1 }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: cb,
            userInfo: refcon
        ) else {
            print("Failed to create CGEventTap.")
            ready.signal()
            done.signal()
            return
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        ready.signal()
        CFRunLoopRunInMode(.defaultMode, 0.8, false)
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
        done.signal()
    }
    t.start()
    ready.wait()
    usleep(100_000)

    let currentPt = CGEvent(source: nil)?.location ?? CGPoint(x: 200, y: 200)
    let source = CGEventSource(stateID: .hidSystemState)
    if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: currentPt, mouseButton: .left) {
        move.setIntegerValueField(.eventSourceUserData, value: lyreEventTag)
        move.post(tap: .cghidEventTap)
        print("Posted 1 tagged mouseMoved at (\(Int(currentPt.x)),\(Int(currentPt.y))) with tag=0x\(String(lyreEventTag, radix: 16))")
    }
    done.wait()

    let res = box.lock.withLock { $0 }
    print("RESULT: sawTagged=\(res.sawTagged) sawUntagged=\(res.sawUntagged)")
    print(res.sawTagged >= 1 ? "PASS: eventSourceUserData round-tripped cleanly through CGEventTap." : "FAIL: tagged event was NOT observed with matching tag!")
}

// MARK: - Discord Deep Probe

func cmdDiscordDeepProbe(args: [String]) {
    let enableManual = args.contains("--enable-manual")
    let resetAfter = args.contains("--reset-after")

    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.hnc.Discord").first else {
        print("Discord (com.hnc.Discord) is not running.")
        exit(1)
    }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.5)

    let (_, beforeVal) = copyAttr(ax, "AXManualAccessibility")
    print("Discord pid=\(app.processIdentifier) before AXManualAccessibility=\(beforeVal.debugDescription)")

    if enableManual {
        let err = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        print("Set AXManualAccessibility=true -> \(axErrorName(err)) (waiting 1500ms...)")
        usleep(1_500_000)
    }

    let t0 = Date()
    let (wErr, rawWins) = copyAttr(ax, kAXWindowsAttribute)
    guard wErr == .success, let wins = rawWins as? [AXUIElement] else {
        print("AXWindows error=\(axErrorName(wErr))")
        exit(1)
    }

    let interesting: Set<String> = ["AXButton", "AXCheckBox", "AXLink", "AXTextArea", "AXTextField", "AXComboBox"]
    var queue: [(AXUIElement, Int, [String])] = wins
        .filter { stringAttr($0, kAXRoleAttribute) == "AXWindow" }
        .map { ($0, 0, ["AXWindow"]) }

    var visited = 0
    var maxDepthSeen = 0
    var minInteractiveDepth = Int.max
    var maxInteractiveDepth = 0
    var roleCounts: [String: Int] = [:]
    var checkboxes: [String] = []
    var sampleInteractive: [String] = []

    let maxDepth = 60
    let maxNodes = 2500
    var idx = 0
    while idx < queue.count && visited < maxNodes {
        let (el, depth, path) = queue[idx]; idx += 1
        AXUIElementSetMessagingTimeout(el, 0.25)
        visited += 1
        if depth > maxDepthSeen { maxDepthSeen = depth }

        let role = stringAttr(el, kAXRoleAttribute) ?? "unknown"
        roleCounts[role, default: 0] += 1

        if interesting.contains(role) {
            minInteractiveDepth = min(minInteractiveDepth, depth)
            maxInteractiveDepth = max(maxInteractiveDepth, depth)
            let title = stringAttr(el, kAXTitleAttribute)
            let desc = stringAttr(el, kAXDescriptionAttribute)
            let id = stringAttr(el, kAXIdentifierAttribute)

            if role == "AXCheckBox" {
                let (vErr, val) = copyAttr(el, kAXValueAttribute)
                let (eErr, en) = copyAttr(el, kAXEnabledAttribute)
                let valStr = vErr == .success ? (val.map { String(describing: $0) } ?? "nil") : axErrorName(vErr)
                let enStr = eErr == .success ? (en.map { String(describing: $0) } ?? "nil") : axErrorName(eErr)
                checkboxes.append("d=\(depth) title=\(title?.debugDescription ?? "nil") desc=\(desc?.debugDescription ?? "nil") value=\(valStr) enabled=\(enStr) actions=\(actionNames(el)) pathTail=\(path.suffix(4).joined(separator: ">"))")
            } else if sampleInteractive.count < 8 && (title != nil || desc != nil) {
                sampleInteractive.append("d=\(depth) \(role) title=\(title?.debugDescription ?? "nil") desc=\(desc?.debugDescription ?? "nil") id=\(id?.debugDescription ?? "nil")")
            }
        }

        if depth < maxDepth {
            for c in childElements(el) {
                let childRole = stringAttr(c, kAXRoleAttribute) ?? "?"
                queue.append((c, depth + 1, path + [childRole]))
            }
        }
    }

    let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
    let topRoles = roleCounts.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key):\($0.value)" }.joined(separator: ", ")
    print("\nWalked \(visited) nodes in \(elapsedMs)ms (maxDepthSeen=\(maxDepthSeen), cap=\(visited >= maxNodes))")
    print("Interactive depth range: \(minInteractiveDepth == Int.max ? "none" : "\(minInteractiveDepth)...\(maxInteractiveDepth)")")
    print("Top roles: [\(topRoles)]")

    print("\nAXCheckBox elements (\(checkboxes.count)):")
    for c in checkboxes.prefix(10) { print("  - \(c)") }

    print("\nSample interactive elements:")
    for s in sampleInteractive { print("  - \(s)") }

    if enableManual && resetAfter {
        let err = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanFalse)
        print("\nReset AXManualAccessibility=false -> \(axErrorName(err))")
    }
}

// MARK: - Entry Point

let cli = Array(CommandLine.arguments.dropFirst())
guard let cmd = cli.first else {
    printUsage()
    exit(0)
}
let rest = Array(cli.dropFirst())

switch cmd {
case "kill-switch-test":
    cmdKillSwitchTest(args: rest)
case "modifier-bleed-test":
    cmdModifierBleedTest(args: rest)
case "self-tag-test":
    cmdSelfTagTest()
case "discord-deep-probe":
    cmdDiscordDeepProbe(args: rest)
case "-h", "--help", "help":
    printUsage()
default:
    print("Unknown command: \(cmd)\n")
    printUsage()
    exit(2)
}
