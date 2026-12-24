import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

public enum RecorderState: Sendable, Equatable {
    case idle
    case recording
    case paused
}

public struct LiveCaptureInfo: Sendable {
    public let latestStep: MacroStep?
    public let rawCount: Int
    public let stepCount: Int
    public let isSecureInput: Bool
    public let isPaused: Bool
    public let ripplePoint: CGPoint?
    public let rippleLabel: String?
    public let appChain: [String]
    public let sequence: UInt64

    public init(
        latestStep: MacroStep?,
        rawCount: Int,
        stepCount: Int,
        isSecureInput: Bool,
        isPaused: Bool,
        ripplePoint: CGPoint?,
        rippleLabel: String?,
        appChain: [String],
        sequence: UInt64 = 0
    ) {
        self.latestStep = latestStep
        self.rawCount = rawCount
        self.stepCount = stepCount
        self.isSecureInput = isSecureInput
        self.isPaused = isPaused
        self.ripplePoint = ripplePoint
        self.rippleLabel = rippleLabel
        self.appChain = appChain
        self.sequence = sequence
    }
}

public final class RecorderEngine: @unchecked Sendable {
    public var onLiveEvent: (@Sendable (LiveCaptureInfo) -> Void)?
    /// Parameter is `true` when stopped via `double-Esc` so the leaked first `Esc` is trimmed.
    public var onStopShortcut: (@Sendable (Bool) -> Void)?

    private enum CaptureMode {
        case macro
        case singleClick(
            excludedQuartzFrames: [CGRect],
            onCaptured: @Sendable (TargetFingerprint) -> Void,
            onCancel: @Sendable () -> Void
        )
    }

    private let resolver = TargetResolver()
    private let coalescer = EventCoalescer()
    private let workerQueue = DispatchQueue(label: "com.lyre.recorder.ax-worker", qos: .userInteractive)
    private let stateLock = NSLock()

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var tapGeneration: UInt64 = 0
    private var sessionID: UInt64 = 0
    private var liveSequence: UInt64 = 0
    private var ignoredWindowNumbers: Set<Int> = []
    private var state: RecorderState = .idle
    private var captureMode: CaptureMode = .macro
    private var rawEntries: [(id: UUID, event: RecordedRawEvent)] = []
    private var activeDragStart: (clickID: UUID, point: CGPoint, time: TimeInterval, button: MouseButtonType, target: TargetFingerprint?)?
    private var lastEscTime: TimeInterval?

    public init() {}

    public func setIgnoredWindowNumbers(_ numbers: Set<Int>) {
        stateLock.lock()
        ignoredWindowNumbers = numbers
        stateLock.unlock()
    }

    private func isSessionActive(_ id: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessionID == id && state != .idle
    }

    private func currentIgnoredWindowNumbers() -> Set<Int> {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ignoredWindowNumbers
    }

    public var currentState: RecorderState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return state
    }

    public func start() -> Bool {
        stopAndBuildSteps()

        stateLock.lock()
        sessionID &+= 1
        liveSequence = 0
        rawEntries = []
        activeDragStart = nil
        lastEscTime = nil
        captureMode = .macro
        state = .recording
        stateLock.unlock()

        return startEventTap()
    }

    public func startSingleClickCapture(
        excludedQuartzFrames: [CGRect] = [],
        onCaptured: @escaping @Sendable (TargetFingerprint) -> Void,
        onCancel: @escaping @Sendable () -> Void
    ) -> Bool {
        stopAndBuildSteps()

        stateLock.lock()
        sessionID &+= 1
        liveSequence = 0
        rawEntries = []
        activeDragStart = nil
        lastEscTime = nil
        captureMode = .singleClick(
            excludedQuartzFrames: excludedQuartzFrames,
            onCaptured: onCaptured,
            onCancel: onCancel
        )
        state = .recording
        stateLock.unlock()

        return startEventTap()
    }

    public func cancelCapture() {
        stopAndBuildSteps()
    }

    private func startEventTap() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        final class StartBox: @unchecked Sendable { var ok = false }
        let okBox = StartBox()

        let t = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)

            let mask: CGEventMask =
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.leftMouseUp.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue) |
                (1 << CGEventType.rightMouseDown.rawValue) |
                (1 << CGEventType.otherMouseDown.rawValue) |
                (1 << CGEventType.scrollWheel.rawValue) |
                (1 << CGEventType.keyDown.rawValue)

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let cb: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let engine = Unmanaged<RecorderEngine>.fromOpaque(refcon).takeUnretainedValue()
                return engine.handleTapEvent(type: type, event: event)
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

            self.stateLock.lock()
            self.tapGeneration &+= 1
            let myTapGeneration = self.tapGeneration
            self.tap = tap
            self.runLoop = rl
            self.stateLock.unlock()

            okBox.ok = true
            ready.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(rl, src, .commonModes)
            self.stateLock.lock()
            if self.tapGeneration == myTapGeneration {
                self.tap = nil
                self.runLoop = nil
            }
            self.stateLock.unlock()
        }
        t.name = "com.lyre.recorder-tap"
        self.thread = t
        t.start()
        ready.wait()
        return okBox.ok
    }

    public func setPaused(_ paused: Bool) {
        stateLock.lock()
        if state != .idle {
            state = paused ? .paused : .recording
        }
        let info = buildLiveInfoLocked(ripplePoint: nil, rippleLabel: nil, isSecure: IsSecureEventInputEnabled())
        stateLock.unlock()
        onLiveEvent?(info)
    }

    public func undoLastStep() {
        stateLock.lock()
        if !rawEntries.isEmpty { rawEntries.removeLast() }
        let info = buildLiveInfoLocked(ripplePoint: nil, rippleLabel: nil, isSecure: IsSecureEventInputEnabled())
        stateLock.unlock()
        onLiveEvent?(info)
    }

    /// Clears captured events to restart recording from zero without tearing down the event tap.
    /// Advancing `sessionID` drops any pre-reset in-flight `workerQueue` AX lookups.
    public func resetCapturedSteps() {
        stateLock.lock()
        guard state != .idle else {
            stateLock.unlock()
            return
        }
        sessionID &+= 1
        rawEntries = []
        activeDragStart = nil
        lastEscTime = nil
        state = .recording
        let info = buildLiveInfoLocked(ripplePoint: nil, rippleLabel: nil, isSecure: IsSecureEventInputEnabled())
        stateLock.unlock()
        onLiveEvent?(info)
    }

    @discardableResult
    public func stopAndBuildSteps(trimTrailingEscape: Bool = false) -> [MacroStep] {
        stateLock.lock()
        let activeTap = tap
        let rl = runLoop
        state = .idle
        captureMode = .macro
        // Advance sessionID instead of calling workerQueue.sync so stopping from the HUD
        // can never deadlock or stall the main thread behind in-flight AX queries.
        sessionID &+= 1
        var snapshot = rawEntries.map(\.event)
        rawEntries = []
        activeDragStart = nil
        stateLock.unlock()

        // Disable tap before stopping its runloop so events aren't blocked during teardown.
        if let activeTap { CGEvent.tapEnable(tap: activeTap, enable: false) }
        if let rl { CFRunLoopStop(rl) }

        if trimTrailingEscape {
            snapshot = RecorderEngine.trimTrailingEsc(from: snapshot)
        }
        return coalescer.coalesce(snapshot)
    }

    public static func replaceClickEntry(
        id: UUID,
        with replacement: RecordedRawEvent,
        in entries: inout [(id: UUID, event: RecordedRawEvent)]
    ) -> Bool {
        guard let idx = entries.firstIndex(where: { entry in
            guard entry.id == id else { return false }
            if case .click = entry.event { return true }
            return false
        }) else {
            return false
        }
        entries.remove(at: idx)
        entries.append((id: UUID(), event: replacement))
        return true
    }

    /// Removes the leaked 1st `Esc` event that preceded a `double-Esc` stop chord.
    public static func trimTrailingEsc(from events: [RecordedRawEvent]) -> [RecordedRawEvent] {
        var copy = events
        if let last = copy.last,
           case .keyDown(_, let kc, let mods, _, _, _, _, _) = last,
           kc == 53 && mods.isEmpty {
            copy.removeLast()
        }
        return copy
    }

    // MARK: - Tap Callback (NO AX CALLS HERE!)

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.lock()
            let t = state != .idle ? tap : nil
            stateLock.unlock()
            if let t { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == LyreConstants.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        stateLock.lock()
        let current = state
        let mode = captureMode
        let mySession = sessionID
        let ignoredWindows = ignoredWindowNumbers
        stateLock.unlock()
        guard current == .recording || current == .paused else { return Unmanaged.passUnretained(event) }

        if case .singleClick(let excludedFrames, let onCaptured, let onCancel) = mode {
            guard current == .recording else { return Unmanaged.passUnretained(event) }
            if type == .keyDown {
                let kc = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                if kc == 53 {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isSessionActive(mySession) else { return }
                        self.stopAndBuildSteps()
                        onCancel()
                    }
                    return nil
                }
            }
            if type == .leftMouseDown || type == .leftMouseUp {
                let point = event.location
                if excludedFrames.contains(where: { $0.contains(point) }) {
                    return Unmanaged.passUnretained(event)
                }
                if type == .leftMouseDown {
                    // Swallow down/up so re-targeting never activates the control underneath.
                    workerQueue.async { [weak self] in
                        guard let self, self.isSessionActive(mySession) else { return }
                        guard let target = self.resolver.captureFingerprint(
                            at: point,
                            ignoredWindowNumbers: ignoredWindows,
                            shouldCancel: { [weak self] in !(self?.isSessionActive(mySession) ?? false) }
                        ),
                              self.isSessionActive(mySession),
                              target.bundleID != Bundle.main.bundleIdentifier
                        else { return }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.isSessionActive(mySession) else { return }
                            self.stopAndBuildSteps()
                            onCaptured(target)
                        }
                    }
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        let now = CFAbsoluteTimeGetCurrent()

        if type == .keyDown {
            let kc = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let mods = KeyModifier.from(cgFlags: event.flags)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            // Allow stop shortcuts even while paused so users are never stranded.
            if !isRepeat && kc == 47 && Set(mods) == [.control, .option, .command] {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isSessionActive(mySession) else { return }
                    self.onStopShortcut?(false)
                }
                return nil
            }
            if !isRepeat && kc == 53 && mods.isEmpty {
                let isDouble: Bool = {
                    stateLock.lock()
                    defer { stateLock.unlock() }
                    if let prev = lastEscTime, now - prev <= 0.45 {
                        lastEscTime = nil
                        return true
                    }
                    lastEscTime = now
                    return false
                }()
                if isDouble {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isSessionActive(mySession) else { return }
                        self.onStopShortcut?(true)
                    }
                    return nil
                }
            }
        }

        guard current == .recording else { return Unmanaged.passUnretained(event) }

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let point = event.location
            let clickCount = Int(event.getIntegerValueField(.mouseEventClickState))
            let mods = KeyModifier.from(cgFlags: event.flags)
            let button: MouseButtonType = type == .rightMouseDown ? .right : (type == .otherMouseDown ? .middle : .left)

            // All AX hit-testing runs off the tap thread to avoid `-25204` and callback timeouts.
            workerQueue.async { [weak self] in
                guard let self, self.isSessionActive(mySession) else { return }
                guard let target = self.resolver.captureFingerprint(
                    at: point,
                    ignoredWindowNumbers: ignoredWindows,
                    shouldCancel: { [weak self] in !(self?.isSessionActive(mySession) ?? false) }
                ) else { return }
                if target.bundleID == Bundle.main.bundleIdentifier { return }

                let clickID = UUID()
                if button == .left {
                    self.stateLock.lock()
                    if self.sessionID == mySession && self.state == .recording {
                        self.activeDragStart = (clickID, point, now, button, target)
                    }
                    self.stateLock.unlock()
                }
                let raw = RecordedRawEvent.click(
                    timestamp: now,
                    button: button,
                    clickCount: max(clickCount, 1),
                    modifiers: mods,
                    target: target
                )
                let label: String = {
                    if let menu = target.menuPath, !menu.isEmpty {
                        return "Menu: \(menu.joined(separator: " → "))"
                    }
                    if target.ax != nil {
                        return "Smart Lock: \(target.displayLabel)"
                    }
                    return "Pinned Spot"
                }()
                self.appendRaw(raw, sessionID: mySession, id: clickID, ripplePoint: point, rippleLabel: label)
            }

        case .leftMouseDragged:
            break

        case .leftMouseUp:
            let upPoint = event.location
            workerQueue.async { [weak self] in
                guard let self, self.isSessionActive(mySession) else { return }
                self.stateLock.lock()
                guard self.sessionID == mySession && self.state == .recording else {
                    self.stateLock.unlock()
                    return
                }
                let dragStart = self.activeDragStart
                self.activeDragStart = nil
                self.stateLock.unlock()

                guard let start = dragStart, let fromTarget = start.target else { return }
                let dist = hypot(upPoint.x - start.point.x, upPoint.y - start.point.y)
                if dist >= 18.0,
                   let toTarget = self.resolver.captureFingerprint(
                       at: upPoint,
                       ignoredWindowNumbers: ignoredWindows,
                       shouldCancel: { [weak self] in !(self?.isSessionActive(mySession) ?? false) }
                   ) {
                    let durationMs = max(Int((now - start.time) * 1000), 100)
                    let dragEvent = RecordedRawEvent.drag(
                        timestamp: now,
                        button: start.button,
                        from: fromTarget,
                        to: toTarget,
                        durationMs: durationMs
                    )
                    self.stateLock.lock()
                    guard self.sessionID == mySession && self.state == .recording else {
                        self.stateLock.unlock()
                        return
                    }
                    if !RecorderEngine.replaceClickEntry(id: start.clickID, with: dragEvent, in: &self.rawEntries) {
                        self.rawEntries.append((id: UUID(), event: dragEvent))
                    }
                    let info = self.buildLiveInfoLocked(
                        ripplePoint: upPoint,
                        rippleLabel: "Drag",
                        isSecure: IsSecureEventInputEnabled()
                    )
                    self.stateLock.unlock()
                    self.onLiveEvent?(info)
                }
            }

        case .scrollWheel:
            let dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
            if abs(dx) > 0.1 || abs(dy) > 0.1 {
                let pt = event.location
                workerQueue.async { [weak self] in
                    guard let self, self.isSessionActive(mySession) else { return }
                    let target = self.resolver.captureFingerprint(
                        at: pt,
                        ignoredWindowNumbers: ignoredWindows,
                        shouldCancel: { [weak self] in !(self?.isSessionActive(mySession) ?? false) }
                    )
                    if target?.bundleID == Bundle.main.bundleIdentifier { return }
                    self.appendRaw(.scroll(timestamp: now, deltaX: dx, deltaY: dy, target: target), sessionID: mySession)
                }
            }

        case .keyDown:
            let kc = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let mods = KeyModifier.from(cgFlags: event.flags)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let isSecure = IsSecureEventInputEnabled()

            var length = 0
            var buffer = [UniChar](repeating: 0, count: 16)
            event.keyboardGetUnicodeString(maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
            let chars: String? = length > 0 ? String(utf16CodeUnits: buffer, count: length) : nil

            // Off-tap focused AX query prevents `-25204` returned when called inside CGEventTap callbacks.
            workerQueue.async { [weak self] in
                guard let self, self.isSessionActive(mySession) else { return }
                let owner = self.attributeFocusedAppOffTap()
                let isGlobalLauncher = kc == 49 && mods == [.command]
                if owner?.bundleID == Bundle.main.bundleIdentifier && !isGlobalLauncher {
                    return
                }
                self.appendRaw(.keyDown(
                    timestamp: now,
                    keyCode: kc,
                    modifiers: mods,
                    characters: chars,
                    isAutorepeat: isRepeat,
                    isSecureInput: isSecure,
                    bundleID: owner?.bundleID,
                    appName: owner?.appName
                ), sessionID: mySession, isSecure: isSecure)
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    private func appendRaw(
        _ event: RecordedRawEvent,
        sessionID expectedSession: UInt64,
        id: UUID = UUID(),
        isSecure: Bool = IsSecureEventInputEnabled(),
        ripplePoint: CGPoint? = nil,
        rippleLabel: String? = nil
    ) {
        stateLock.lock()
        guard sessionID == expectedSession && state == .recording else {
            stateLock.unlock()
            return
        }
        rawEntries.append((id: id, event: event))
        let info = buildLiveInfoLocked(ripplePoint: ripplePoint, rippleLabel: rippleLabel, isSecure: isSecure)
        stateLock.unlock()
        onLiveEvent?(info)
    }

    private func buildLiveInfoLocked(ripplePoint: CGPoint?, rippleLabel: String?, isSecure: Bool) -> LiveCaptureInfo {
        liveSequence &+= 1
        let events = rawEntries.map(\.event)
        let steps = coalescer.coalesce(events)
        var chain: [String] = []
        for event in events {
            let name: String?
            switch event {
            case .click(_, _, _, _, let t): name = t.appName
            case .menuSelect(_, _, let n, _): name = n
            case .drag(_, _, let from, _, _): name = from.appName
            case .scroll(_, _, _, let t): name = t?.appName
            case .keyDown(_, _, _, _, _, _, _, let n): name = n
            }
            if let name, !name.isEmpty, chain.last != name {
                chain.append(name)
            }
        }
        return LiveCaptureInfo(
            latestStep: steps.last,
            rawCount: rawEntries.count,
            stepCount: steps.count,
            isSecureInput: isSecure,
            isPaused: state == .paused,
            ripplePoint: ripplePoint,
            rippleLabel: rippleLabel,
            appChain: Array(chain.suffix(4)),
            sequence: liveSequence
        )
    }

    private func attributeFocusedAppOffTap() -> (bundleID: String, appName: String)? {
        let ownPID = getpid()
        if let fm = NSWorkspace.shared.frontmostApplication,
           fm.processIdentifier == ownPID,
           let overlay = AXHelpers.topVisibleKnownOverlay() {
            return (overlay.bundleID, overlay.appName)
        }
        let sys = AXUIElementCreateSystemWide()
        AXHelpers.setTimeout(sys, seconds: 0.35)
        let (err, raw) = AXHelpers.copyAttribute(sys, kAXFocusedUIElementAttribute)
        if err == .success, let raw {
            let el = raw as! AXUIElement
            var pid: pid_t = 0
            if AXUIElementGetPid(el, &pid) == .success, pid != 0,
               let app = NSRunningApplication(processIdentifier: pid),
               let bid = app.bundleIdentifier {
                return (bid, app.localizedName ?? bid)
            }
        }

        if let overlay = AXHelpers.topVisibleKnownOverlay() {
            return (overlay.bundleID, overlay.appName)
        }

        if let fm = NSWorkspace.shared.frontmostApplication, let bid = fm.bundleIdentifier {
            return (bid, fm.localizedName ?? bid)
        }
        return nil
    }
}
