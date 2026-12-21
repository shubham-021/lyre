import CoreGraphics
import Foundation

public enum SafetyAbortReason: Sendable, Equatable {
    case killSwitchDoubleEsc
    case killSwitchChord
    case userMouseMoved
    case userKeyPressed
    case cancelled
}

/// Thread-safe ledger tracking every currently held synthetic key/button so aborts leave nothing stuck.
public final class InputLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var heldKeyCodes: Set<CGKeyCode> = []
    private var heldMouseButtons: Set<CGMouseButton> = []

    public init() {}

    public func keyDown(_ keyCode: CGKeyCode) {
        lock.lock()
        heldKeyCodes.insert(keyCode)
        lock.unlock()
    }

    public func keyUp(_ keyCode: CGKeyCode) {
        lock.lock()
        heldKeyCodes.remove(keyCode)
        lock.unlock()
    }

    public func mouseDown(_ button: CGMouseButton) {
        lock.lock()
        heldMouseButtons.insert(button)
        lock.unlock()
    }

    public func mouseUp(_ button: CGMouseButton) {
        lock.lock()
        heldMouseButtons.remove(button)
        lock.unlock()
    }

    public func drain() -> (keys: [CGKeyCode], buttons: [CGMouseButton]) {
        lock.lock()
        defer { lock.unlock() }
        let k = Array(heldKeyCodes)
        let b = Array(heldMouseButtons)
        heldKeyCodes.removeAll()
        heldMouseButtons.removeAll()
        return (k, b)
    }

    public func flushSyntheticReleases() {
        let (keys, buttons) = drain()
        let source = CGEventSource(stateID: .hidSystemState)
        for kc in keys {
            if let up = CGEvent(keyboardEventSource: source, virtualKey: kc, keyDown: false) {
                up.flags = []
                up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                up.post(tap: .cghidEventTap)
            }
        }
        let cursor = CGEvent(source: nil)?.location ?? .zero
        for btn in buttons {
            let type: CGEventType
            switch btn {
            case .left: type = .leftMouseUp
            case .right: type = .rightMouseUp
            default: type = .otherMouseUp
            }
            if let up = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: cursor, mouseButton: btn) {
                up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                up.post(tap: .cghidEventTap)
            }
        }
    }
}

/// Dedicated high-priority (`QOS_CLASS_USER_INTERACTIVE`) kill-switch & user-interrupt monitor.
/// Uses `.defaultTap` so `⌃⌥⌘.` and the aborting 2nd `Esc` are swallowed instead of leaking into apps.
public final class SafetyMonitor: @unchecked Sendable {
    public let ledger = InputLedger()

    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var isMonitoring = false
    private var monitorUserInterrupt = false
    private var abortReason: SafetyAbortReason?
    private var lastEscTime: TimeInterval?
    private var mouseOriginForInterrupt: CGPoint?
    private var onAbortHandler: (@Sendable (SafetyAbortReason) -> Void)?

    public init() {}

    public var currentAbortReason: SafetyAbortReason? {
        lock.lock()
        defer { lock.unlock() }
        return abortReason
    }

    public func resetAbort() {
        lock.lock()
        abortReason = nil
        lastEscTime = nil
        mouseOriginForInterrupt = nil
        lock.unlock()
    }

    public func start(
        detectUserInterrupt: Bool,
        onAbort: @escaping @Sendable (SafetyAbortReason) -> Void
    ) -> Bool {
        stop()

        lock.lock()
        abortReason = nil
        lastEscTime = nil
        mouseOriginForInterrupt = detectUserInterrupt ? CGEvent(source: nil)?.location : nil
        monitorUserInterrupt = detectUserInterrupt
        onAbortHandler = onAbort
        isMonitoring = true
        lock.unlock()

        let ready = DispatchSemaphore(value: 0)
        final class StartBox: @unchecked Sendable { var ok = false }
        let startBox = StartBox()

        let t = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)

            var mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            if detectUserInterrupt {
                mask |= (1 << CGEventType.mouseMoved.rawValue)
            }

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let cb: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<SafetyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return monitor.handleEvent(type: type, event: event)
            }

            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: cb,
                userInfo: refcon
            ) else {
                ready.signal()
                return
            }

            let rl = CFRunLoopGetCurrent()
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.lock.lock()
            self.tap = tap
            self.runLoop = rl
            self.lock.unlock()

            startBox.ok = true
            ready.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(rl, src, .commonModes)
            self.lock.lock()
            self.tap = nil
            self.runLoop = nil
            self.isMonitoring = false
            self.lock.unlock()
        }
        t.name = "com.lyre.safety-monitor"
        self.thread = t
        t.start()
        ready.wait()
        return startBox.ok
    }

    public func stop() {
        lock.lock()
        let rl = runLoop
        onAbortHandler = nil
        isMonitoring = false
        lock.unlock()
        if let rl { CFRunLoopStop(rl) }
    }

    public static func waitForModifiersReleased(timeoutMs: Int = LyreConstants.modifierReleaseTimeoutMs) -> Bool {
        let mask: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
        let deadline = CFAbsoluteTimeGetCurrent() + Double(timeoutMs) / 1000.0
        while CFAbsoluteTimeGetCurrent() < deadline {
            if CGEventSource.flagsState(.hidSystemState).intersection(mask).isEmpty {
                return true
            }
            usleep(10_000)
        }
        return CGEventSource.flagsState(.hidSystemState).intersection(mask).isEmpty
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let t = tap
            lock.unlock()
            if let t { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == LyreConstants.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        if type == .mouseMoved {
            let shouldInterrupt: Bool = {
                lock.lock()
                defer { lock.unlock() }
                guard monitorUserInterrupt, abortReason == nil, let origin = mouseOriginForInterrupt else {
                    return false
                }
                let pt = event.location
                let dist = hypot(pt.x - origin.x, pt.y - origin.y)
                return dist > 80.0
            }()
            if shouldInterrupt {
                triggerAbort(.userMouseMoved)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return Unmanaged.passUnretained(event)
        }

        let kc = event.getIntegerValueField(.keyboardEventKeycode)
        let modMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        let flags = event.flags.intersection(modMask)
        let now = CFAbsoluteTimeGetCurrent()

        if kc == 47 && flags == [.maskControl, .maskAlternate, .maskCommand] {
            triggerAbort(.killSwitchChord)
            return nil
        }

        // Pass the 1st Esc through so overlays like Raycast still receive single Esc; swallow only the 2nd.
        if kc == 53 && flags.isEmpty {
            let isSecondEsc: Bool = {
                lock.lock()
                defer { lock.unlock() }
                if let prev = lastEscTime, now - prev <= 0.45 {
                    lastEscTime = nil
                    return true
                }
                lastEscTime = now
                return false
            }()
            if isSecondEsc {
                triggerAbort(.killSwitchDoubleEsc)
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        let interrupt = {
            lock.lock()
            defer { lock.unlock() }
            return monitorUserInterrupt && abortReason == nil
        }()
        if interrupt {
            triggerAbort(.userKeyPressed)
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    private func triggerAbort(_ reason: SafetyAbortReason) {
        let handler: (@Sendable (SafetyAbortReason) -> Void)?
        lock.lock()
        guard abortReason == nil else {
            lock.unlock()
            return
        }
        abortReason = reason
        handler = onAbortHandler
        let rl = runLoop
        lock.unlock()

        ledger.flushSyntheticReleases()
        handler?(reason)
        if let rl { CFRunLoopStop(rl) }
    }
}
