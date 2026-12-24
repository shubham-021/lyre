import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public enum PlaybackError: Error, LocalizedError, Sendable {
    case overlayAlreadyOpen(appName: String, bundleID: String)
    case missingApp(appName: String, bundleID: String)
    case safetyTapUnavailable
    case aborted(SafetyAbortReason)
    case stepFailed(stepIndex: Int, stepID: UUID, message: String)
    case silentPressNotPossible(stepIndex: Int, reason: String)

    public var errorDescription: String? {
        switch self {
        case .overlayAlreadyOpen(let name, _):
            return "\(name) is already open — close it and try again."
        case .missingApp(let name, _):
            return "\(name) isn't open right now."
        case .safetyTapUnavailable:
            return "Couldn't start Lyre's safety guard. Check Accessibility permission."
        case .aborted(let reason):
            switch reason {
            case .killSwitchDoubleEsc, .killSwitchChord: return "Stopped safely."
            case .userMouseMoved: return "Paused — you moved the mouse."
            case .userKeyPressed: return "Paused — you pressed a key."
            case .cancelled: return "Stopped."
            }
        case .stepFailed(let idx, _, let msg):
            return "Step \(idx + 1): \(msg)"
        case .silentPressNotPossible(let idx, let reason):
            return "Step \(idx + 1) can't run silently: \(reason)"
        }
    }
}

public struct DryRunTarget: Sendable, Identifiable {
    public let id: UUID
    public let stepIndex: Int
    public let label: String
    public let tier: String?
    public let screenPoint: CGPoint?
    public let errorMessage: String?

    public init(
        id: UUID,
        stepIndex: Int,
        label: String,
        tier: String?,
        screenPoint: CGPoint?,
        errorMessage: String?
    ) {
        self.id = id
        self.stepIndex = stepIndex
        self.label = label
        self.tier = tier
        self.screenPoint = screenPoint
        self.errorMessage = errorMessage
    }
}

public struct PlaybackOptions: Sendable {
    public var allowAlreadyOpenOverlay: Bool
    public var forceSilentProbe: Bool
    public var textOverrides: [UUID: String]
    public var onCheckpoint: (@Sendable (String) async -> Bool)?
    public var onStepStart: (@Sendable (Int, MacroStep) -> Void)?

    public init(
        allowAlreadyOpenOverlay: Bool = false,
        forceSilentProbe: Bool = false,
        textOverrides: [UUID: String] = [:],
        onCheckpoint: (@Sendable (String) async -> Bool)? = nil,
        onStepStart: (@Sendable (Int, MacroStep) -> Void)? = nil
    ) {
        self.allowAlreadyOpenOverlay = allowAlreadyOpenOverlay
        self.forceSilentProbe = forceSilentProbe
        self.textOverrides = textOverrides
        self.onCheckpoint = onCheckpoint
        self.onStepStart = onStepStart
    }
}

public actor PlaybackEngine {
    private let resolver = TargetResolver()
    private let safety = SafetyMonitor()
    private var isPlaying = false

    public init() {}

    public func stopCurrentRun() {
        safety.ledger.flushSyntheticReleases()
        safety.stop()
    }

    public func previewDryRun(_ macro: LyreMacro) async -> [DryRunTarget] {
        let screens = await MainActor.run { () -> [CGRect] in
            guard let primaryMaxY = NSScreen.screens.first?.frame.maxY else { return [] }
            return NSScreen.screens.map { s in
                CGRect(x: s.frame.minX, y: primaryMaxY - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            }
        }
        let rule = macro.scope.windowRule
        let resolver = self.resolver
        return await Task.detached(priority: .userInitiated) {
            var results: [DryRunTarget] = []
            for (idx, step) in macro.steps.enumerated() {
                switch step.kind {
                case .click(let c):
                    if c.target.isOverlay || c.target.menuPath != nil {
                        continue
                    }
                    do {
                        let resolved = try resolver.resolve(target: c.target, windowRule: rule, allowPinnedFallback: true)
                        let tierLabel: String = {
                            switch resolved.tier {
                            case .menuBar: return "Menu"
                            case .smartLockAX: return "Smart Lock"
                            case .pinnedSpot: return "Pinned Spot"
                            }
                        }()
                        if resolved.tier != .menuBar && !c.target.isOverlay && !screens.isEmpty && !TargetResolver.isWindowVisiblyPlaced(quartzFrame: resolved.windowFrame, quartzScreens: screens) {
                            results.append(DryRunTarget(
                                id: step.id,
                                stepIndex: idx,
                                label: step.userFriendlyLabel,
                                tier: tierLabel,
                                screenPoint: nil,
                                errorMessage: "\(c.target.appName ?? "App") is on another workspace"
                            ))
                        } else {
                            results.append(DryRunTarget(
                                id: step.id,
                                stepIndex: idx,
                                label: c.target.displayLabel,
                                tier: tierLabel,
                                screenPoint: resolved.tier == .menuBar ? nil : resolved.screenPoint,
                                errorMessage: nil
                            ))
                        }
                    } catch {
                        results.append(DryRunTarget(
                            id: step.id,
                            stepIndex: idx,
                            label: step.userFriendlyLabel,
                            tier: nil,
                            screenPoint: nil,
                            errorMessage: error.localizedDescription
                        ))
                    }
                case .drag(let d):
                    if let resolved = try? resolver.resolve(target: d.from, windowRule: rule, allowPinnedFallback: true) {
                        results.append(DryRunTarget(
                            id: step.id,
                            stepIndex: idx,
                            label: "Drag from \(d.from.displayLabel)",
                            tier: resolved.tier == .smartLockAX ? "Smart Lock" : "Pinned Spot",
                            screenPoint: resolved.screenPoint,
                            errorMessage: nil
                        ))
                    } else {
                        results.append(DryRunTarget(
                            id: step.id,
                            stepIndex: idx,
                            label: step.userFriendlyLabel,
                            tier: nil,
                            screenPoint: nil,
                            errorMessage: "Couldn't spot drag start"
                        ))
                    }
                case .menuSelect:
                    results.append(DryRunTarget(id: step.id, stepIndex: idx, label: step.userFriendlyLabel, tier: "Menu", screenPoint: nil, errorMessage: nil))
                default:
                    results.append(DryRunTarget(id: step.id, stepIndex: idx, label: step.userFriendlyLabel, tier: nil, screenPoint: nil, errorMessage: nil))
                }
            }
            return results
        }.value
    }

    public func run(_ macro: LyreMacro, options: PlaybackOptions = PlaybackOptions()) async throws {
        guard !isPlaying else { return }
        isPlaying = true
        defer {
            safety.ledger.flushSyntheticReleases()
            safety.stop()
            isPlaying = false
        }

        let isSilent = options.forceSilentProbe || macro.execution.mode == .silent

        if macro.scope.kind == .appAction, let lockedBID = macro.scope.lockedBundleID {
            let appName = macro.scope.lockedAppName ?? lockedBID
            if AXHelpers.primaryRunningApp(bundleID: lockedBID) == nil {
                switch macro.scope.missingAppPolicy {
                case .abort, .notify:
                    throw PlaybackError.missingApp(appName: appName, bundleID: lockedBID)
                case .launch:
                    try await launchAppAndWait(bundleID: lockedBID, timeoutMs: 5000)
                }
            }
        }

        // Abort before firing any step if the launch overlay is already open.
        if !options.allowAlreadyOpenOverlay, let first = macro.steps.first,
           case .keyShortcut(let ks) = first.kind,
           let hint = ks.overlayHint,
           hint.abortIfAlreadyVisible,
           AXHelpers.isOverlayVisible(bundleID: hint.expectedBundleID) {
            throw PlaybackError.overlayAlreadyOpen(appName: hint.appName, bundleID: hint.expectedBundleID)
        }

        let originalCursor = CGEvent(source: nil)?.location
        let previousApp = NSWorkspace.shared.frontmostApplication

        // User-interrupt detection applies to Foreground mode only; Silent Mode must never pause on user input.
        let safetyStarted = safety.start(detectUserInterrupt: !isSilent) { _ in }
        guard safetyStarted else {
            throw PlaybackError.safetyTapUnavailable
        }

        if !isSilent {
            _ = SafetyMonitor.waitForModifiersReleased(timeoutMs: LyreConstants.modifierReleaseTimeoutMs)
        }

        let eventSource = CGEventSource(stateID: .hidSystemState)
        var lastClickContext: (bundleID: String, windowTitle: String?, localPoint: CGPoint)?
        var previousStepWasClick = false

        for (idx, step) in macro.steps.enumerated() {
            if let reason = safety.currentAbortReason {
                throw PlaybackError.aborted(reason)
            }
            options.onStepStart?(idx, step)

            if idx > 0 {
                let movedFar = Self.clickMovedSignificantly(from: lastClickContext, to: step)
                let waitMs = Self.computedInterStepDelayMs(
                    step: step,
                    previousStepWasClick: previousStepWasClick,
                    timingMode: macro.execution.timingMode,
                    previousClickMovedFar: movedFar
                )
                if waitMs > 0 {
                    try await interruptibleSleep(ms: waitMs)
                }
            }

            do {
                try await executeStep(
                    step,
                    index: idx,
                    macro: macro,
                    isSilent: isSilent,
                    eventSource: eventSource,
                    options: options,
                    lastClickContext: &lastClickContext
                )
            } catch let err as PlaybackError {
                throw err
            } catch {
                throw PlaybackError.stepFailed(stepIndex: idx, stepID: step.id, message: error.localizedDescription)
            }

            if case .click = step.kind {
                previousStepWasClick = true
            } else {
                previousStepWasClick = false
            }
        }

        if !isSilent {
            if macro.execution.restoreCursor, let originalCursor {
                if let move = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: originalCursor, mouseButton: .left) {
                    move.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                    move.post(tap: .cghidEventTap)
                }
            }
            if macro.execution.restorePreviousApp, let previousApp {
                _ = previousApp.activate()
            }
        }
    }

    // MARK: - Step Dispatch

    private func executeStep(
        _ step: MacroStep,
        index: Int,
        macro: LyreMacro,
        isSilent: Bool,
        eventSource: CGEventSource?,
        options: PlaybackOptions,
        lastClickContext: inout (bundleID: String, windowTitle: String?, localPoint: CGPoint)?
    ) async throws {
        switch step.kind {
        case .delay(let d):
            try await interruptibleSleep(ms: d.milliseconds)

        case .openAppOrURL(let o):
            if let urlStr = o.urlString, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            } else if let bid = o.bundleID {
                try await launchAppAndWait(bundleID: bid, timeoutMs: step.timeoutMs)
            }

        case .waitForApp(let w):
            try await waitUntil(timeoutMs: step.timeoutMs) {
                AXHelpers.primaryRunningApp(bundleID: w.bundleID) != nil
            }

        case .waitForOverlay(let w):
            // Wait for AX focus readiness on the overlay itself to avoid typing during open animation.
            try await waitUntil(timeoutMs: max(step.timeoutMs, 2000)) {
                guard AXHelpers.isOverlayVisible(bundleID: w.bundleID),
                      let app = AXHelpers.primaryRunningApp(bundleID: w.bundleID)
                else { return false }
                let appAX = AXUIElementCreateApplication(app.processIdentifier)
                AXHelpers.setTimeout(appAX, seconds: 0.25)
                let (err, val) = AXHelpers.copyAttribute(appAX, kAXFocusedUIElementAttribute)
                return err == .success && val != nil
            }
            try await interruptibleSleep(ms: 60)

        case .waitForElement(let w):
            let rule = macro.scope.windowRule
            try await waitUntil(timeoutMs: step.timeoutMs) { [resolver] in
                (try? resolver.resolve(target: w.target, windowRule: rule, allowPinnedFallback: false)) != nil
            }

        case .humanCheckpoint(let cp):
            let resume = await (options.onCheckpoint?(cp.prompt) ?? true)
            if !resume { throw PlaybackError.aborted(.cancelled) }

        case .menuSelect(let m):
            guard let app = AXHelpers.primaryRunningApp(bundleID: m.bundleID) else {
                throw TargetResolutionError.appNotRunning(m.appName ?? m.bundleID)
            }
            let appAX = AXUIElementCreateApplication(app.processIdentifier)
            AXHelpers.setTimeout(appAX)
            guard let item = AXHelpers.findMenuItem(appAX: appAX, path: m.menuPath) else {
                throw TargetResolutionError.elementNotFound(m.menuPath.joined(separator: " → "))
            }
            let err = AXUIElementPerformAction(item, kAXPressAction as CFString)
            guard err == .success else {
                throw PlaybackError.stepFailed(stepIndex: index, stepID: step.id, message: "Couldn't trigger menu item.")
            }

        case .click(let c):
            // Wait for window-title transition when consecutive clicks in the same app targeted different tabs/pages.
            if let prev = lastClickContext,
               prev.bundleID == c.target.bundleID,
               let expectedTitle = c.target.windowTitleAtRecord,
               !expectedTitle.isEmpty,
               expectedTitle != prev.windowTitle {
                try? await waitUntil(timeoutMs: max(step.timeoutMs, 2500)) {
                    guard let app = AXHelpers.primaryRunningApp(bundleID: c.target.bundleID) else { return false }
                    return AXHelpers.axWindows(for: app.processIdentifier).contains { win in
                        let title = AXHelpers.stringAttribute(win, kAXTitleAttribute) ?? ""
                        return title.localizedCaseInsensitiveContains(expectedTitle)
                            || expectedTitle.localizedCaseInsensitiveContains(title) && !title.isEmpty
                    }
                }
                try await interruptibleSleep(ms: 120)
            }

            // Raise and settle the target window BEFORE resolving coordinates so tiling managers
            // (e.g. AeroSpace parking inactive windows off-screen) move it into place first.
            if !isSilent && !c.target.isOverlay,
               let app = AXHelpers.primaryRunningApp(bundleID: c.target.bundleID) {
                let initialWin = AXHelpers.axWindows(for: app.processIdentifier).first
                ensureWindowRaised(pid: app.processIdentifier, windowElement: initialWin)
                try await waitForWindowVisibleOnScreen(pid: app.processIdentifier, timeoutMs: 650)
            }

            let resolved = try await resolveWithRetry(
                target: c.target,
                windowRule: macro.scope.windowRule,
                timeoutMs: step.timeoutMs
            )
            let localPt = CGPoint(
                x: c.target.pinned.normalizedX * c.target.pinned.recordedWindowWidth,
                y: c.target.pinned.normalizedY * c.target.pinned.recordedWindowHeight
            )
            lastClickContext = (c.target.bundleID, c.target.windowTitleAtRecord, localPt)

            if let el = resolved.element,
               let currentBool = AXHelpers.booleanValueAttribute(el) {
                if c.actionSemantics == .ensureOn && currentBool == true { return }
                if c.actionSemantics == .ensureOff && currentBool == false { return }
            }

            if isSilent {
                guard let el = resolved.element else {
                    throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "No Smart Lock element found.")
                }
                let err = AXUIElementPerformAction(el, kAXPressAction as CFString)
                guard err == .success else {
                    throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "App rejected background press.")
                }
            } else {
                _ = SafetyMonitor.waitForModifiersReleased(timeoutMs: 250)
                try resolver.verifySafetyGate(
                    expectedBundleID: c.target.bundleID,
                    at: resolved.screenPoint,
                    isOverlayTarget: c.target.isOverlay
                )
                postClick(
                    at: resolved.screenPoint,
                    button: c.button,
                    clickCount: c.clickCount,
                    modifiers: c.modifiers,
                    source: eventSource
                )
            }

        case .keyShortcut(let k):
            guard !isSilent else {
                throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "Keyboard shortcuts need foreground focus.")
            }
            postVirtualKey(
                keyCode: k.keyCode,
                flags: k.modifiers.reduce(CGEventFlags()) { $0.union($1.cgFlag) },
                source: eventSource,
                holdMs: 20
            )
            if k.overlayHint != nil {
                try await interruptibleSleep(ms: 80)
            }

        case .textBlock(let t):
            guard !isSilent else {
                throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "Typing needs foreground focus.")
            }
            let textToType = Self.resolvedText(for: step.id, defaultValue: t.value, overrides: options.textOverrides)
            guard !textToType.isEmpty else { return }
            // Isolated `.privateState` prevents prior chord modifiers (e.g. Cmd+Space) from bleeding onto typed text.
            let unicodeSource = CGEventSource(stateID: .privateState)
            for ch in textToType {
                if let reason = safety.currentAbortReason {
                    throw PlaybackError.aborted(reason)
                }
                if ch == "\n" {
                    postVirtualKey(keyCode: 36, flags: [], source: unicodeSource, holdMs: 8)
                } else if ch == "\t" {
                    postVirtualKey(keyCode: 48, flags: [], source: unicodeSource, holdMs: 8)
                } else {
                    postUnicodeScalar(String(ch), source: unicodeSource)
                }
                if t.charDelayMs > 0 {
                    try await interruptibleSleep(ms: t.charDelayMs)
                }
            }

        case .scroll(let s):
            guard !isSilent else {
                throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "Scrolling needs foreground focus.")
            }
            if let target = s.target {
                let resolved = try resolver.resolve(target: target, windowRule: macro.scope.windowRule)
                if let move = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: resolved.screenPoint, mouseButton: .left) {
                    move.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                    move.post(tap: .cghidEventTap)
                }
            }
            if let scroll = CGEvent(
                scrollWheelEvent2Source: eventSource,
                units: .pixel,
                wheelCount: 2,
                wheel1: Int32(s.deltaY),
                wheel2: Int32(s.deltaX),
                wheel3: 0
            ) {
                scroll.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                scroll.post(tap: .cghidEventTap)
            }

        case .drag(let d):
            guard !isSilent else {
                throw PlaybackError.silentPressNotPossible(stepIndex: index, reason: "Dragging needs foreground focus.")
            }
            let from = try resolver.resolve(target: d.from, windowRule: macro.scope.windowRule)
            let to = try resolver.resolve(target: d.to, windowRule: macro.scope.windowRule)
            ensureWindowRaised(pid: from.pid, windowElement: from.windowElement)
            try resolver.verifySafetyGate(expectedBundleID: d.from.bundleID, at: from.screenPoint)
            try await postDrag(from: from.screenPoint, to: to.screenPoint, button: d.button, durationMs: d.durationMs, source: eventSource)
        }
    }

    // MARK: - Helpers

    public static func resolvedText(for stepID: UUID, defaultValue: String, overrides: [UUID: String]) -> String {
        overrides[stepID] ?? defaultValue
    }

    public static func clickMovedSignificantly(
        from prev: (bundleID: String, windowTitle: String?, localPoint: CGPoint)?,
        to step: MacroStep,
        threshold: CGFloat = 30
    ) -> Bool {
        guard let prev, case .click(let c) = step.kind else { return false }
        if prev.bundleID != c.target.bundleID { return true }
        let next = CGPoint(
            x: c.target.pinned.normalizedX * c.target.pinned.recordedWindowWidth,
            y: c.target.pinned.normalizedY * c.target.pinned.recordedWindowHeight
        )
        return hypot(next.x - prev.localPoint.x, next.y - prev.localPoint.y) > threshold
    }

    public static func computedInterStepDelayMs(
        step: MacroStep,
        previousStepWasClick: Bool,
        timingMode: ExecutionConfig.TimingMode,
        previousClickMovedFar: Bool = false
    ) -> Int {
        switch timingMode {
        case .recorded:
            guard let gap = step.recordedDelayMs else { return 0 }
            return min(max(gap, 0), 15_000)
        case .smart:
            let needsFocusSettle: Bool = {
                if !previousStepWasClick { return false }
                switch step.kind {
                case .textBlock, .keyShortcut: return true
                default: return false
                }
            }()
            if let gap = step.recordedDelayMs {
                if needsFocusSettle { return min(max(gap, 120), 600) }
                // Preserve brief popover-open waits when moving to a different button.
                if previousStepWasClick && previousClickMovedFar && gap >= 500 {
                    return min(gap, 1000)
                }
                return min(max(gap, 0), 250)
            }
            return needsFocusSettle ? 250 : 0
        }
    }

    private func waitForWindowVisibleOnScreen(pid: pid_t, timeoutMs: Int) async throws {
        let screens = await MainActor.run { () -> [CGRect] in
            guard let primaryMaxY = NSScreen.screens.first?.frame.maxY else { return [] }
            return NSScreen.screens.map { s in
                CGRect(x: s.frame.minX, y: primaryMaxY - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            }
        }
        guard !screens.isEmpty else { return }

        let deadline = CFAbsoluteTimeGetCurrent() + Double(max(timeoutMs, 100)) / 1000.0
        var lastFrame: CGRect?
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let reason = safety.currentAbortReason { throw PlaybackError.aborted(reason) }
            if let win = AXHelpers.axWindows(for: pid).first, let frame = AXHelpers.frame(win) {
                let visible = TargetResolver.isWindowVisiblyPlaced(quartzFrame: frame, quartzScreens: screens)
                let settled = lastFrame.map {
                    abs($0.origin.x - frame.origin.x) < 2 && abs($0.origin.y - frame.origin.y) < 2
                } ?? false
                if visible && settled { return }
                lastFrame = frame
            }
            try await interruptibleSleep(ms: 40)
        }
    }

    private func resolveWithRetry(
        target: TargetFingerprint,
        windowRule: WindowRule,
        timeoutMs: Int
    ) async throws -> ResolvedTarget {
        // Skip retry polling when neither menu path nor Smart Lock AX target exists.
        let hasSmartTarget = (target.menuPath?.isEmpty == false) || TargetResolver.isSmartLockEligible(ax: target.ax)
        if !hasSmartTarget {
            return try resolver.resolve(target: target, windowRule: windowRule, allowPinnedFallback: true)
        }

        let deadline = CFAbsoluteTimeGetCurrent() + Double(max(timeoutMs, 100)) / 1000.0
        var lastError: Error?

        while CFAbsoluteTimeGetCurrent() < deadline {
            if let reason = safety.currentAbortReason { throw PlaybackError.aborted(reason) }
            do {
                return try resolver.resolve(target: target, windowRule: windowRule, allowPinnedFallback: false)
            } catch {
                lastError = error
                try await interruptibleSleep(ms: 80)
            }
        }
        if let resolved = try? resolver.resolve(target: target, windowRule: windowRule, allowPinnedFallback: true) {
            return resolved
        }
        throw lastError ?? TargetResolutionError.elementNotFound(target.displayLabel)
    }

    private func ensureWindowRaised(pid: pid_t, windowElement: AXUIElement?) {
        var didChangeFocus = false
        if let app = NSRunningApplication(processIdentifier: pid) {
            if app.isHidden {
                _ = app.unhide()
                didChangeFocus = true
            }
            if !app.isActive {
                _ = app.activate()
                didChangeFocus = true
            }
        }
        if let win = windowElement {
            AXHelpers.setTimeout(win, seconds: 0.4)
            let isMinimized = AXHelpers.boolAttribute(win, kAXMinimizedAttribute) == true
            if isMinimized {
                _ = AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                didChangeFocus = true
            }
            if didChangeFocus {
                _ = AXUIElementPerformAction(win, kAXRaiseAction as CFString)
            }
        }
        // Settle only when focus/visibility actually changed.
        if didChangeFocus {
            usleep(120_000)
        }
    }

    private func postClick(
        at point: CGPoint,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: [KeyModifier],
        source: CGEventSource?
    ) {
        let flags = modifiers.reduce(CGEventFlags()) { $0.union($1.cgFlag) }
        let cgBtn: CGMouseButton = button == .right ? .right : (button == .middle ? .center : .left)
        let downType: CGEventType = button == .right ? .rightMouseDown : (button == .middle ? .otherMouseDown : .leftMouseDown)
        let upType: CGEventType = button == .right ? .rightMouseUp : (button == .middle ? .otherMouseUp : .leftMouseUp)

        // Emit one down/up pair per recorded mouseDown step; forward `clickCount` as `.mouseEventClickState`
        // so double/triple clicks register without multiplying across consecutive steps.
        let clickState = Int64(max(clickCount, 1))
        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: cgBtn),
           let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: cgBtn) {
            down.flags = flags
            up.flags = flags
            down.setIntegerValueField(.mouseEventClickState, value: clickState)
            up.setIntegerValueField(.mouseEventClickState, value: clickState)
            down.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
            up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)

            safety.ledger.mouseDown(cgBtn)
            down.post(tap: .cghidEventTap)
            usleep(15_000)
            up.post(tap: .cghidEventTap)
            safety.ledger.mouseUp(cgBtn)
        }
    }

    private func postDrag(
        from: CGPoint,
        to: CGPoint,
        button: MouseButtonType,
        durationMs: Int,
        source: CGEventSource?
    ) async throws {
        let cgBtn: CGMouseButton = button == .right ? .right : .left
        let downType: CGEventType = button == .right ? .rightMouseDown : .leftMouseDown
        let dragType: CGEventType = button == .right ? .rightMouseDragged : .leftMouseDragged
        let upType: CGEventType = button == .right ? .rightMouseUp : .leftMouseUp

        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: from, mouseButton: cgBtn) else { return }
        down.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
        safety.ledger.mouseDown(cgBtn)
        down.post(tap: .cghidEventTap)

        let steps = max(durationMs / 16, 4)
        for i in 1...steps {
            if let reason = safety.currentAbortReason { throw PlaybackError.aborted(reason) }
            let t = CGFloat(i) / CGFloat(steps)
            let pt = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            if let move = CGEvent(mouseEventSource: source, mouseType: dragType, mouseCursorPosition: pt, mouseButton: cgBtn) {
                move.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
                move.post(tap: .cghidEventTap)
            }
            try await interruptibleSleep(ms: 16)
        }

        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: to, mouseButton: cgBtn) {
            up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
            up.post(tap: .cghidEventTap)
        }
        safety.ledger.mouseUp(cgBtn)
    }

    private func postVirtualKey(keyCode: UInt16, flags: CGEventFlags, source: CGEventSource?, holdMs: UInt32) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)

        safety.ledger.keyDown(keyCode)
        down.post(tap: .cghidEventTap)
        if holdMs > 0 { usleep(holdMs * 1000) }
        up.post(tap: .cghidEventTap)
        safety.ledger.keyUp(keyCode)

        // Clear chord modifiers explicitly so WindowServer and target apps don't leave modifiers latched.
        if !flags.isEmpty, let clear = CGEvent(source: source) {
            clear.type = .flagsChanged
            clear.flags = []
            clear.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
            clear.post(tap: .cghidEventTap)
        }
    }

    private func postUnicodeScalar(_ scalar: String, source: CGEventSource?) {
        let utf16 = Array(scalar.utf16)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
        else { return }
        down.flags = []
        up.flags = []
        down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        down.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: LyreConstants.syntheticEventTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func launchAppAndWait(bundleID: String, timeoutMs: Int) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw PlaybackError.missingApp(appName: bundleID, bundleID: bundleID)
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        try await waitUntil(timeoutMs: timeoutMs) {
            AXHelpers.primaryRunningApp(bundleID: bundleID) != nil
        }
    }

    private func waitUntil(timeoutMs: Int, predicate: @Sendable () -> Bool) async throws {
        let deadline = CFAbsoluteTimeGetCurrent() + Double(max(timeoutMs, 100)) / 1000.0
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let reason = safety.currentAbortReason { throw PlaybackError.aborted(reason) }
            if predicate() { return }
            try await interruptibleSleep(ms: 40)
        }
        if !predicate() {
            throw PlaybackError.stepFailed(stepIndex: 0, stepID: UUID(), message: "Timed out waiting for app or button.")
        }
    }

    private func interruptibleSleep(ms: Int) async throws {
        var remaining = ms
        while remaining > 0 {
            if let reason = safety.currentAbortReason { throw PlaybackError.aborted(reason) }
            let slice = min(remaining, 25)
            try await Task.sleep(for: .milliseconds(slice))
            remaining -= slice
        }
    }
}
