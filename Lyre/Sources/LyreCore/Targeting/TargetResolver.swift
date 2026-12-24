import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct ResolvedTarget {
    public enum Tier: String, Sendable {
        case menuBar
        case smartLockAX
        case pinnedSpot
    }

    public let tier: Tier
    public let pid: pid_t
    public let windowElement: AXUIElement?
    public let windowFrame: CGRect
    public let element: AXUIElement?
    public let screenPoint: CGPoint
    public let score: Int
}

public enum TargetResolutionError: Error, LocalizedError, Sendable {
    case appNotRunning(String)
    case windowNotFound(String)
    case windowGuardFailed(expected: String, actual: String?)
    case elementNotFound(String)
    case safetyGateMismatch(expectedBundleID: String, hitBundleID: String?)

    public var errorDescription: String? {
        switch self {
        case .appNotRunning(let name):
            return "\(name) isn't open right now."
        case .windowNotFound(let name):
            return "Couldn't find an open window for \(name)."
        case .windowGuardFailed(let expected, let actual):
            let seen = actual.map { " (found \"\($0)\")" } ?? ""
            return "Paused — window didn't match \"\(expected)\"\(seen)."
        case .elementNotFound(let label):
            return "Couldn't spot \(label) — click it once to re-link."
        case .safetyGateMismatch(let expected, let hit):
            let other = hit ?? "something else"
            return "Stopped safely — \(other) was covering \(expected)."
        }
    }
}

public final class TargetResolver: Sendable {
    public init() {}

    /// Container roles must never be Smart Lock click targets because clicking their center misses inner controls.
    public static let nonLockableContainerRoles: Set<String> = [
        "AXWebArea", "AXScrollArea", "AXWindow", "AXSheet", "AXSplitGroup", "AXApplication",
        "AXRow", "AXCell",
    ]
    public static let interactiveRoles: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox",
        "AXMenuItem", "AXTab", "AXDisclosureTriangle", "AXSlider",
    ]
    private static let wakeableContainerRoles: Set<String> = [
        "AXWebArea", "AXRow", "AXCell",
    ]

    /// Selects the smallest-area non-container interactive candidate containing `point`.
    public static func pickSmallestContainingIndex(
        candidates: [(isInteractive: Bool, isContainer: Bool, frame: CGRect)],
        point: CGPoint
    ) -> Int? {
        var bestIndex: Int?
        var bestArea = CGFloat.greatestFiniteMagnitude
        for (idx, c) in candidates.enumerated() {
            guard c.isInteractive && !c.isContainer else { continue }
            guard c.frame.width > 1 && c.frame.height > 1 else { continue }
            guard c.frame.insetBy(dx: -1, dy: -1).contains(point) else { continue }
            let area = c.frame.width * c.frame.height
            if area < bestArea {
                bestArea = area
                bestIndex = idx
            }
        }
        return bestIndex
    }

    public static func isSmartLockEligible(ax: AXFingerprint?) -> Bool {
        guard let ax else { return false }
        if nonLockableContainerRoles.contains(ax.role) { return false }
        let hasLabel = (ax.semanticLabel?.isEmpty == false) || (ax.identifier?.isEmpty == false)
        // Reject unlabeled generic wrappers so they don't match unrelated AXGroup elements at replay time.
        if !hasLabel && !interactiveRoles.contains(ax.role) { return false }
        return true
    }

    private static let ignoredCaptureBundleIDs: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.WindowManager",
    ]

    /// Evaluates the front-to-back window stack for record-time capture, ignoring click-through overlays
    /// and unbundled chrome daemons while flagging our own interactive windows so AX never queries self.
    public static func captureWindowHit(
        in windows: [OnScreenWindowInfo],
        at point: CGPoint,
        ownPID: pid_t,
        ignoredWindowNumbers: Set<Int> = [],
        bundleIDLookup: (pid_t) -> String?
    ) -> (isOwnWindow: Bool, window: OnScreenWindowInfo?) {
        for win in windows where win.alpha > 0.05 && win.bounds.contains(point) {
            if ignoredWindowNumbers.contains(win.windowNumber) { continue }
            if win.ownerPID == ownPID {
                return (true, win)
            }
            guard let bid = bundleIDLookup(win.ownerPID) else { continue }
            if ignoredCaptureBundleIDs.contains(bid) { continue }
            return (false, win)
        }
        return (false, nil)
    }

    // MARK: - Capture (Record Time)

    public func captureFingerprint(
        at screenPoint: CGPoint,
        ignoredWindowNumbers: Set<Int> = [],
        shouldCancel: (() -> Bool)? = nil
    ) -> TargetFingerprint? {
        if shouldCancel?() == true { return nil }

        let ownPID = getpid()
        let windowHit = TargetResolver.captureWindowHit(
            in: AXHelpers.onScreenWindows(),
            at: screenPoint,
            ownPID: ownPID,
            ignoredWindowNumbers: ignoredWindowNumbers,
            bundleIDLookup: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        )
        // Skip before calling AXUIElementCopyElementAtPosition so stopping via the HUD never self-deadlocks.
        if windowHit.isOwnWindow { return nil }
        let topCGWin = windowHit.window

        let sys = AXUIElementCreateSystemWide()
        AXHelpers.setTimeout(sys, seconds: 0.5)

        var axHit: AXUIElement?
        var axErr = AXUIElementCopyElementAtPosition(sys, Float(screenPoint.x), Float(screenPoint.y), &axHit)
        if shouldCancel?() == true { return nil }

        var pid: pid_t = 0
        if axErr == .success, let axHit {
            AXUIElementGetPid(axHit, &pid)
            if pid == ownPID { return nil }
            AXHelpers.setTimeout(axHit, seconds: 0.4)
        }
        if pid == 0, let topCGWin {
            pid = topCGWin.ownerPID
        }
        if pid == ownPID { return nil }
        guard pid != 0, let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier
        else { return nil }

        // Wake lazy Electron/Chromium AX trees briefly and reset only if this call enabled it.
        var didWakeManual = false
        defer {
            if didWakeManual {
                AXHelpers.setEnhancedAXState(pid: pid, manual: false, enhanced: nil)
            }
        }
        if let hit = axHit,
           let hitRole = AXHelpers.stringAttribute(hit, kAXRoleAttribute),
           TargetResolver.wakeableContainerRoles.contains(hitRole) {
            let appAX = AXUIElementCreateApplication(pid)
            AXHelpers.setTimeout(appAX, seconds: 0.4)
            let wasManual = AXHelpers.boolAttribute(appAX, "AXManualAccessibility") == true
            if !wasManual {
                AXHelpers.setEnhancedAXState(pid: pid, manual: true, enhanced: nil)
                didWakeManual = true
                for wait in [UInt32(80_000), UInt32(180_000)] {
                    if shouldCancel?() == true { return nil }
                    usleep(wait)
                    if shouldCancel?() == true { return nil }
                    var retryHit: AXUIElement?
                    let rErr = AXUIElementCopyElementAtPosition(sys, Float(screenPoint.x), Float(screenPoint.y), &retryHit)
                    if rErr == .success, let retryHit {
                        var retryPID: pid_t = 0
                        AXUIElementGetPid(retryHit, &retryPID)
                        if retryPID == ownPID { return nil }
                        axHit = retryHit
                        axErr = rErr
                        let retryRole = AXHelpers.stringAttribute(retryHit, kAXRoleAttribute) ?? ""
                        if !TargetResolver.nonLockableContainerRoles.contains(retryRole) {
                            break
                        }
                    }
                }
            }
        }

        if shouldCancel?() == true { return nil }

        // Electron hit-testing often stops at `AXRow`/`AXCell`/`AXGroup` even with manual AX awake;
        // drill down to the smallest interactive child whose bounds contain `screenPoint`.
        if let hit = axHit,
           let hitRole = AXHelpers.stringAttribute(hit, kAXRoleAttribute),
           (hitRole == "AXRow" || hitRole == "AXCell" || hitRole == "AXGroup"),
           let drilled = deepestInteractiveChild(under: hit, containing: screenPoint, shouldCancel: shouldCancel) {
            axHit = drilled
        }

        if shouldCancel?() == true { return nil }

        let appName = app.localizedName ?? bundleID
        let isOverlay = LyreConstants.knownOverlayBundleIDs.contains(bundleID)

        var winTitle: String?
        var winFrame = topCGWin?.bounds ?? CGRect(x: 0, y: 0, width: 1, height: 1)

        if let hit = axHit {
            let (winErr, rawWin) = AXHelpers.copyAttribute(hit, kAXWindowAttribute)
            if winErr == .success, let rawWin {
                let winEl = rawWin as! AXUIElement
                AXHelpers.setTimeout(winEl, seconds: 0.4)
                winTitle = AXHelpers.stringAttribute(winEl, kAXTitleAttribute)
                if let f = AXHelpers.frame(winEl), f.width > 10, f.height > 10 {
                    winFrame = f
                }
            }
        }

        // Promote unlabeled inner AXGroups (1–3 parents) to a compact labeled interactive control.
        if let hit = axHit,
           let promoted = promoteUnlabeledContainerIfNeeded(hit, windowFrame: winFrame) {
            axHit = promoted
        }

        let pinned = TargetGeometry.makePinnedSpot(
            screenPoint: screenPoint,
            windowFrame: winFrame,
            isOverlay: isOverlay
        )

        var menuPath: [String]?
        var axFingerprint: AXFingerprint?
        if let hit = axHit {
            menuPath = AXHelpers.menuPathIfMenuItem(hit)
            let candidate = buildAXFingerprint(for: hit, bundleID: bundleID)
            let frame = AXHelpers.frame(hit)
            let isTooBig = frame.map { f in
                winFrame.width > 50 && winFrame.height > 50
                    && f.width > winFrame.width * 0.7
                    && f.height > winFrame.height * 0.7
            } ?? false
            if menuPath != nil || (!isTooBig && TargetResolver.isSmartLockEligible(ax: candidate)) {
                axFingerprint = candidate
            }
        }

        return TargetFingerprint(
            bundleID: bundleID,
            appName: appName,
            isOverlay: isOverlay,
            windowTitleAtRecord: winTitle,
            menuPath: menuPath,
            ax: axFingerprint,
            visual: nil,
            pinned: pinned
        )
    }

    private func deepestInteractiveChild(
        under root: AXUIElement,
        containing point: CGPoint,
        maxDepth: Int = 8,
        maxNodes: Int = 120,
        shouldCancel: (() -> Bool)? = nil
    ) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var idx = 0
        var visited = 0
        var foundElements: [AXUIElement] = []
        var foundCandidates: [(isInteractive: Bool, isContainer: Bool, frame: CGRect)] = []

        while idx < queue.count && visited < maxNodes {
            if shouldCancel?() == true { return nil }
            let (el, depth) = queue[idx]
            idx += 1
            visited += 1
            AXHelpers.setTimeout(el, seconds: 0.15)

            let frame = AXHelpers.frame(el)
            if let frame, frame.width > 1, frame.height > 1,
               !frame.insetBy(dx: -2, dy: -2).contains(point) {
                continue
            }

            if depth > 0, let frame {
                let role = AXHelpers.stringAttribute(el, kAXRoleAttribute) ?? ""
                let isContainer = TargetResolver.nonLockableContainerRoles.contains(role)
                let isInteractive = TargetResolver.interactiveRoles.contains(role)
                if isInteractive && !isContainer {
                    foundElements.append(el)
                    foundCandidates.append((true, false, frame))
                }
            }

            if depth < maxDepth {
                for child in AXHelpers.children(el) {
                    queue.append((child, depth + 1))
                }
            }
        }

        guard let best = TargetResolver.pickSmallestContainingIndex(candidates: foundCandidates, point: point) else {
            return nil
        }
        return foundElements[best]
    }

    private func promoteUnlabeledContainerIfNeeded(_ hit: AXUIElement, windowFrame: CGRect) -> AXUIElement? {
        let role = AXHelpers.stringAttribute(hit, kAXRoleAttribute) ?? ""
        let label = AXHelpers.stringAttribute(hit, kAXTitleAttribute)
            ?? AXHelpers.stringAttribute(hit, kAXDescriptionAttribute)
            ?? AXHelpers.stringAttribute(hit, kAXIdentifierAttribute)
        guard role == "AXGroup" && (label == nil || label!.isEmpty) else { return nil }

        var cur = hit
        for _ in 0..<3 {
            guard let par = AXHelpers.parent(cur) else { break }
            AXHelpers.setTimeout(par, seconds: 0.2)
            let pRole = AXHelpers.stringAttribute(par, kAXRoleAttribute) ?? ""
            if TargetResolver.nonLockableContainerRoles.contains(pRole) { break }
            let pLabel = AXHelpers.stringAttribute(par, kAXTitleAttribute)
                ?? AXHelpers.stringAttribute(par, kAXDescriptionAttribute)
                ?? AXHelpers.stringAttribute(par, kAXIdentifierAttribute)
            if TargetResolver.interactiveRoles.contains(pRole), let pLabel, !pLabel.isEmpty {
                if let f = AXHelpers.frame(par),
                   f.width < max(windowFrame.width * 0.65, 200),
                   f.height < max(windowFrame.height * 0.4, 100) {
                    return par
                }
            }
            cur = par
        }
        return nil
    }

    private func buildAXFingerprint(for element: AXUIElement, bundleID: String) -> AXFingerprint {
        let role = AXHelpers.stringAttribute(element, kAXRoleAttribute) ?? "AXUnknown"
        let subrole = AXHelpers.stringAttribute(element, kAXSubroleAttribute)
        let title = AXHelpers.stringAttribute(element, kAXTitleAttribute)
        let desc = AXHelpers.stringAttribute(element, kAXDescriptionAttribute)
        let identifier = AXHelpers.stringAttribute(element, kAXIdentifierAttribute)
        let boolVal = AXHelpers.booleanValueAttribute(element)
        let actions = AXHelpers.actionNames(element)

        var ancestors: [String] = []
        var siblingIndex: Int?
        var anchor: AnchorElement?
        var cur = element

        if let par = AXHelpers.parent(element) {
            AXHelpers.setTimeout(par, seconds: 0.25)
            let sibs = AXHelpers.children(par)
            if let idx = sibs.firstIndex(where: { CFEqual($0, element) }) {
                siblingIndex = idx
            }
            anchor = findAnchor(in: sibs, excluding: element)
        }

        for _ in 0..<10 {
            guard let par = AXHelpers.parent(cur) else { break }
            AXHelpers.setTimeout(par, seconds: 0.2)
            let r = AXHelpers.stringAttribute(par, kAXRoleAttribute) ?? "AXUnknown"
            ancestors.append(r)
            if anchor == nil && (r == "AXRow" || r == "AXCell" || r == "AXGroup") {
                anchor = findAnchor(in: AXHelpers.children(par), excluding: element)
            }
            if r == "AXWindow" { break }
            cur = par
        }

        let isGecko = bundleID.contains("zen") || bundleID.contains("firefox")
        let isElectron = bundleID.contains("Discord") || bundleID.contains("Slack") || bundleID.contains("VSCode") || bundleID.contains("Notion")

        return AXFingerprint(
            role: role,
            subrole: subrole,
            title: title,
            descriptionText: desc,
            identifier: identifier,
            booleanValue: boolVal,
            ancestorPath: ancestors.reversed(),
            siblingIndex: siblingIndex,
            anchor: anchor,
            requiresManualAX: isElectron,
            requiresEnhancedUI: isGecko,
            observedActions: actions
        )
    }

    private func findAnchor(in siblings: [AXUIElement], excluding target: AXUIElement) -> AnchorElement? {
        for sib in siblings.prefix(12) {
            if CFEqual(sib, target) { continue }
            AXHelpers.setTimeout(sib, seconds: 0.15)
            let role = AXHelpers.stringAttribute(sib, kAXRoleAttribute) ?? ""
            guard role == "AXStaticText" || role == "AXHeading" || role == "AXLink" else { continue }
            let text = AXHelpers.stringAttribute(sib, kAXTitleAttribute)
                ?? AXHelpers.stringAttribute(sib, kAXValueAttribute)
                ?? AXHelpers.stringAttribute(sib, kAXDescriptionAttribute)
            if let text, text.count >= 2, text.count <= 80 {
                return AnchorElement(role: role, text: text, relation: .sameRow)
            }
        }
        return nil
    }

    // MARK: - Resolution (Replay Time)

    public func resolve(
        target: TargetFingerprint,
        windowRule: WindowRule = WindowRule(),
        allowPinnedFallback: Bool = true
    ) throws -> ResolvedTarget {
        guard let app = AXHelpers.primaryRunningApp(bundleID: target.bundleID) else {
            throw TargetResolutionError.appNotRunning(target.appName ?? target.bundleID)
        }
        let pid = app.processIdentifier
        let appAX = AXUIElementCreateApplication(pid)
        AXHelpers.setTimeout(appAX)

        if let menuPath = target.menuPath, !menuPath.isEmpty,
           let menuEl = AXHelpers.findMenuItem(appAX: appAX, path: menuPath) {
            let pt = AXHelpers.frame(menuEl).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
            return ResolvedTarget(
                tier: .menuBar,
                pid: pid,
                windowElement: nil,
                windowFrame: .zero,
                element: menuEl,
                screenPoint: pt,
                score: 1000
            )
        }

        let windows = AXHelpers.axWindows(for: pid)
        guard let windowEl = try selectWindow(from: windows, appName: target.appName ?? target.bundleID, rule: windowRule) else {
            if target.isOverlay, allowPinnedFallback,
               let overlayWin = AXHelpers.visibleOverlayWindows(bundleID: target.bundleID).first {
                let pt = TargetGeometry.resolveScreenPoint(for: target.pinned, in: overlayWin.bounds)
                return ResolvedTarget(
                    tier: .pinnedSpot,
                    pid: pid,
                    windowElement: nil,
                    windowFrame: overlayWin.bounds,
                    element: nil,
                    screenPoint: pt,
                    score: 0
                )
            }
            throw TargetResolutionError.windowNotFound(target.appName ?? target.bundleID)
        }

        let winFrame = AXHelpers.frame(windowEl) ?? .zero

        if let axFP = target.ax, TargetResolver.isSmartLockEligible(ax: axFP) {
            let appAX = AXUIElementCreateApplication(pid)
            AXHelpers.setTimeout(appAX, seconds: 0.4)
            let wasEnhanced = AXHelpers.boolAttribute(appAX, "AXEnhancedUserInterface") == true
            let wasManual = AXHelpers.boolAttribute(appAX, "AXManualAccessibility") == true

            var didWakeEnhanced = false
            var didWakeManual = false
            if !wasEnhanced && (axFP.requiresEnhancedUI || AXHelpers.looksLikeShallowTree(pid: pid)) {
                AXHelpers.setEnhancedAXState(pid: pid, manual: nil, enhanced: true)
                didWakeEnhanced = true
            }
            if !wasManual && axFP.requiresManualAX {
                AXHelpers.setEnhancedAXState(pid: pid, manual: true, enhanced: nil)
                didWakeManual = true
            }
            defer {
                // Only reset flags enabled by this call so VoiceOver/screen readers stay intact.
                if didWakeEnhanced || didWakeManual {
                    AXHelpers.setEnhancedAXState(
                        pid: pid,
                        manual: didWakeManual ? false : nil,
                        enhanced: didWakeEnhanced ? false : nil
                    )
                }
            }

            var match = findBestAXMatch(in: windowEl, fingerprint: axFP)
            if match == nil && (didWakeManual || didWakeEnhanced) {
                let waits: [UInt32] = [100_000, 200_000, 400_000]
                for w in waits {
                    usleep(w)
                    if let found = findBestAXMatch(in: windowEl, fingerprint: axFP) {
                        match = found
                        break
                    }
                }
            }

            if let match {
                if let frame = AXHelpers.frame(match.element), winFrame.width > 10, !winFrame.intersects(frame) {
                    let acts = AXHelpers.actionNames(match.element)
                    if acts.contains("AXScrollToVisible") {
                        _ = AXUIElementPerformAction(match.element, "AXScrollToVisible" as CFString)
                        usleep(120_000)
                    }
                }
                let finalFrame = AXHelpers.frame(match.element) ?? .zero
                let pt: CGPoint
                if finalFrame.width > 1, finalFrame.height > 1 {
                    pt = CGPoint(x: finalFrame.midX, y: finalFrame.midY)
                } else {
                    pt = TargetGeometry.resolveScreenPoint(for: target.pinned, in: winFrame)
                }
                return ResolvedTarget(
                    tier: .smartLockAX,
                    pid: pid,
                    windowElement: windowEl,
                    windowFrame: winFrame,
                    element: match.element,
                    screenPoint: pt,
                    score: match.score
                )
            }
        }

        if allowPinnedFallback && winFrame.width > 10 && winFrame.height > 10 {
            let pt = TargetGeometry.resolveScreenPoint(for: target.pinned, in: winFrame)
            return ResolvedTarget(
                tier: .pinnedSpot,
                pid: pid,
                windowElement: windowEl,
                windowFrame: winFrame,
                element: nil,
                screenPoint: pt,
                score: 0
            )
        }

        throw TargetResolutionError.elementNotFound(target.displayLabel)
    }

    public static let ignoredSafetyGateBundleIDs: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.WindowManager",
        "com.apple.notificationcenterui",
    ]

    public static func isWindowVisiblyPlaced(quartzFrame: CGRect, quartzScreens: [CGRect]) -> Bool {
        guard quartzFrame.width > 10 && quartzFrame.height > 10 else { return false }
        let area = quartzFrame.width * quartzFrame.height
        for screen in quartzScreens {
            let inter = quartzFrame.intersection(screen)
            guard !inter.isNull && !inter.isEmpty else { continue }
            let interArea = inter.width * inter.height
            if interArea >= min(area * 0.25, 200 * 200) {
                return true
            }
        }
        return false
    }

    /// Evaluates filtered front-to-back window stack at `point`, skipping click-through/system overlays.
    /// Returns `nil` when clear (no real window blocks `expectedBundleID`), or the blocking owner name.
    public static func blockingWindowOwner(
        in windows: [OnScreenWindowInfo],
        expectedBundleID: String,
        at point: CGPoint,
        ownPID: pid_t,
        isOverlayTarget: Bool,
        bundleIDLookup: (pid_t) -> String?
    ) -> String? {
        for win in windows where win.alpha > 0.05 && win.bounds.contains(point) {
            if win.ownerPID == ownPID { continue }
            let bid = bundleIDLookup(win.ownerPID)
            if let bid, ignoredSafetyGateBundleIDs.contains(bid) { continue }
            // Window-border / status-bar helper daemons (e.g. JankyBorders, sketchybar) expose no app bundleID.
            if bid == nil { continue }
            // When targeting a normal app window, ignore floating system chrome layers unless it's a known overlay.
            if !isOverlayTarget && win.layer > 0 {
                if let bid, !LyreConstants.knownOverlayBundleIDs.contains(bid) {
                    continue
                }
            }
            if bid == expectedBundleID { return nil }
            let owner = NSRunningApplication(processIdentifier: win.ownerPID)?.localizedName ?? bid ?? win.ownerName
            return owner
        }
        return nil
    }

    /// Verifies that the actual click target at `screenPoint` belongs to `expectedBundleID`.
    public func verifySafetyGate(expectedBundleID: String, at screenPoint: CGPoint, isOverlayTarget: Bool = false) throws {
        // AX hit-testing follows real event routing, naturally skipping click-through layers
        // such as `com.apple.screencaptureui` and JankyBorders.
        let sys = AXUIElementCreateSystemWide()
        AXHelpers.setTimeout(sys, seconds: 0.3)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(sys, Float(screenPoint.x), Float(screenPoint.y), &hit) == .success,
           let hit {
            var hitPID: pid_t = 0
            if AXUIElementGetPid(hit, &hitPID) == .success, hitPID != 0,
               let hitApp = NSRunningApplication(processIdentifier: hitPID),
               let hitBID = hitApp.bundleIdentifier {
                if hitBID == expectedBundleID { return }
                if hitPID != getpid(),
                   !TargetResolver.ignoredSafetyGateBundleIDs.contains(hitBID) {
                    throw TargetResolutionError.safetyGateMismatch(
                        expectedBundleID: expectedBundleID,
                        hitBundleID: hitApp.localizedName ?? hitBID
                    )
                }
            }
        }

        let windows = AXHelpers.onScreenWindows()
        if let blocker = TargetResolver.blockingWindowOwner(
            in: windows,
            expectedBundleID: expectedBundleID,
            at: screenPoint,
            ownPID: getpid(),
            isOverlayTarget: isOverlayTarget,
            bundleIDLookup: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        ) {
            throw TargetResolutionError.safetyGateMismatch(
                expectedBundleID: expectedBundleID,
                hitBundleID: blocker
            )
        }
    }

    /// Static pre-check only; `kAXPressAction` can still silently no-op and requires a live probe.
    public static func evaluateSilentModeEligibility(for macro: LyreMacro) -> SilentModeVerdict {
        for (idx, step) in macro.steps.enumerated() {
            let n = idx + 1
            switch step.kind {
            case .menuSelect:
                continue
            case .click(let c):
                if c.target.isOverlay {
                    return SilentModeVerdict(state: .ineligible, reason: "Step \(n) targets a floating overlay that closes when unfocused.")
                }
                if c.button != .left || c.clickCount != 1 || !c.modifiers.isEmpty {
                    return SilentModeVerdict(state: .ineligible, reason: "Step \(n) uses a special click that requires foreground focus.")
                }
                guard let ax = c.target.ax else {
                    return SilentModeVerdict(state: .ineligible, reason: "Step \(n) uses a Pinned Spot with no Smart Lock button.")
                }
                if !ax.observedActions.contains(kAXPressAction) {
                    return SilentModeVerdict(state: .ineligible, reason: "Step \(n) doesn't support background pressing.")
                }
            case .scroll:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) is a scroll.")
            case .drag:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) is a drag.")
            case .keyShortcut:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) sends a keyboard shortcut.")
            case .textBlock:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) types text.")
            case .delay, .waitForApp, .waitForElement, .openAppOrURL:
                continue
            case .waitForOverlay:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) waits for a floating overlay.")
            case .humanCheckpoint:
                return SilentModeVerdict(state: .ineligible, reason: "Step \(n) pauses for your review.")
            }
        }
        if macro.execution.silentVerdict.state == .working || macro.execution.silentVerdict.state == .failed {
            return macro.execution.silentVerdict
        }
        return SilentModeVerdict(
            state: .untested,
            reason: "Ready for a quick background test."
        )
    }

    // MARK: - Private Matching

    private func selectWindow(from windows: [AXUIElement], appName: String, rule: WindowRule) throws -> AXUIElement? {
        guard !windows.isEmpty else { return nil }
        switch rule.mode {
        case .frontmost, .any:
            return windows.first
        case .titleContains:
            let needle = (rule.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { return windows.first }
            if let hit = windows.first(where: {
                (AXHelpers.stringAttribute($0, kAXTitleAttribute) ?? "").localizedCaseInsensitiveContains(needle)
            }) {
                return hit
            }
            if rule.strictGuard {
                let firstTitle = AXHelpers.stringAttribute(windows[0], kAXTitleAttribute)
                throw TargetResolutionError.windowGuardFailed(expected: needle, actual: firstTitle)
            }
            return nil
        case .titleRegex:
            let pattern = rule.value ?? ""
            guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return windows.first
            }
            if let hit = windows.first(where: { win in
                let title = AXHelpers.stringAttribute(win, kAXTitleAttribute) ?? ""
                let range = NSRange(title.startIndex..<title.endIndex, in: title)
                return regex.firstMatch(in: title, range: range) != nil
            }) {
                return hit
            }
            if rule.strictGuard {
                let firstTitle = AXHelpers.stringAttribute(windows[0], kAXTitleAttribute)
                throw TargetResolutionError.windowGuardFailed(expected: pattern, actual: firstTitle)
            }
            return nil
        }
    }

    private func findBestAXMatch(
        in window: AXUIElement,
        fingerprint fp: AXFingerprint,
        maxDepth: Int = LyreConstants.defaultAXMaxDepth,
        maxNodes: Int = LyreConstants.defaultAXMaxNodes
    ) -> (element: AXUIElement, score: Int)? {
        var queue: [(AXUIElement, Int, [String])] = [(window, 0, ["AXWindow"])]
        var visited = 0
        var idx = 0
        var best: (element: AXUIElement, score: Int)?

        let targetLabel = fp.semanticLabel?.lowercased()

        while idx < queue.count && visited < maxNodes {
            let (el, depth, path) = queue[idx]
            idx += 1
            visited += 1
            AXHelpers.setTimeout(el, seconds: 0.2)

            let role = AXHelpers.stringAttribute(el, kAXRoleAttribute) ?? "AXUnknown"
            if role == fp.role {
                var score = 10
                if let sub = fp.subrole, AXHelpers.stringAttribute(el, kAXSubroleAttribute) == sub {
                    score += 15
                }
                if let id = fp.identifier, !id.isEmpty, AXHelpers.stringAttribute(el, kAXIdentifierAttribute) == id {
                    score += 80
                }

                let candTitle = AXHelpers.stringAttribute(el, kAXTitleAttribute)
                let candDesc = AXHelpers.stringAttribute(el, kAXDescriptionAttribute)
                let candLabel = (candTitle ?? candDesc)?.lowercased()

                if let targetLabel, !targetLabel.isEmpty {
                    if candLabel == targetLabel {
                        score += 60
                    } else if let candLabel, candLabel.contains(targetLabel) || targetLabel.contains(candLabel) {
                        score += 25
                    } else {
                        score -= 15
                    }
                }

                let tailLen = min(path.count, fp.ancestorPath.count, 5)
                if tailLen > 0 {
                    let a = path.suffix(tailLen)
                    let b = fp.ancestorPath.suffix(tailLen)
                    let matches = zip(a, b).filter { $0 == $1 }.count
                    score += matches * 3
                }

                if let anchor = fp.anchor, let par = AXHelpers.parent(el) {
                    let sibs = AXHelpers.children(par)
                    if let sibIdx = fp.siblingIndex, sibIdx < sibs.count, CFEqual(sibs[sibIdx], el) {
                        score += 8
                    }
                    if rowContainsText(sibs, text: anchor.text) {
                        score += 45
                    }
                }

                let elFrame = AXHelpers.frame(el)
                let spansWindow = elFrame.map { f in
                    let wf = AXHelpers.frame(window) ?? .zero
                    return wf.width > 50 && wf.height > 50 && f.width > wf.width * 0.7 && f.height > wf.height * 0.7
                } ?? false
                let minScore = targetLabel != nil ? 45 : (fp.identifier != nil ? 60 : 50)
                if !spansWindow && score >= minScore {
                    if best == nil || score > best!.score {
                        best = (el, score)
                        if score >= 150 { return best }
                    }
                }
            }

            if depth < maxDepth {
                for child in AXHelpers.children(el) {
                    let cr = AXHelpers.stringAttribute(child, kAXRoleAttribute) ?? "AXUnknown"
                    queue.append((child, depth + 1, path + [cr]))
                }
            }
        }
        return best
    }

    private func rowContainsText(_ siblings: [AXUIElement], text: String) -> Bool {
        let needle = text.lowercased()
        for sib in siblings.prefix(12) {
            AXHelpers.setTimeout(sib, seconds: 0.1)
            let combined = [
                AXHelpers.stringAttribute(sib, kAXTitleAttribute),
                AXHelpers.stringAttribute(sib, kAXValueAttribute),
                AXHelpers.stringAttribute(sib, kAXDescriptionAttribute),
            ].compactMap { $0?.lowercased() }
            if combined.contains(where: { $0.contains(needle) }) {
                return true
            }
        }
        return false
    }
}
