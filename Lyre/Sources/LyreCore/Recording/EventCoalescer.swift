import Foundation

public enum RecordedRawEvent: Sendable, Equatable {
    case click(
        timestamp: TimeInterval,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: [KeyModifier],
        target: TargetFingerprint
    )
    case menuSelect(
        timestamp: TimeInterval,
        bundleID: String,
        appName: String?,
        menuPath: [String]
    )
    case drag(
        timestamp: TimeInterval,
        button: MouseButtonType,
        from: TargetFingerprint,
        to: TargetFingerprint,
        durationMs: Int
    )
    case scroll(
        timestamp: TimeInterval,
        deltaX: Double,
        deltaY: Double,
        target: TargetFingerprint?
    )
    case keyDown(
        timestamp: TimeInterval,
        keyCode: UInt16,
        modifiers: [KeyModifier],
        characters: String?,
        isAutorepeat: Bool,
        isSecureInput: Bool,
        bundleID: String?,
        appName: String?
    )
}

/// Magic Bridge recommendation when every captured step belongs to one non-overlay app.
public struct AppLockSuggestion: Sendable, Equatable {
    public let bundleID: String
    public let appName: String
    public let stepCount: Int

    public init(bundleID: String, appName: String, stepCount: Int) {
        self.bundleID = bundleID
        self.appName = appName
        self.stepCount = stepCount
    }
}

public struct EventCoalescer: Sendable {
    public var idleAnnotateThresholdSeconds: TimeInterval
    public var scrollCoalesceWindowSeconds: TimeInterval

    public init(
        idleAnnotateThresholdSeconds: TimeInterval = 1.5,
        scrollCoalesceWindowSeconds: TimeInterval = 0.25
    ) {
        self.idleAnnotateThresholdSeconds = idleAnnotateThresholdSeconds
        self.scrollCoalesceWindowSeconds = scrollCoalesceWindowSeconds
    }

    public func coalesce(_ events: [RecordedRawEvent]) -> [MacroStep] {
        var steps: [MacroStep] = []
        var lastTimestamp: TimeInterval?
        var lastStepEmitTimestamp: TimeInterval?
        var lastBundleID: String?
        var textBuffer: String = ""
        var textStartTimestamp: TimeInterval?
        var textBundleID: String?
        var lastScrollTime: TimeInterval?

        func gapMs(at ts: TimeInterval) -> Int? {
            guard let prev = lastStepEmitTimestamp else { return nil }
            let delta = Int((ts - prev) * 1000.0)
            return max(delta, 0)
        }

        func flushTextBuffer() {
            guard !textBuffer.isEmpty else { return }
            let startTS = textStartTimestamp
            let delay = startTS.flatMap { gapMs(at: $0) }
            steps.append(MacroStep(
                kind: .textBlock(TextBlockStep(
                    value: textBuffer,
                    isSecret: false,
                    inputMethod: .unicodeEvents,
                    charDelayMs: LyreConstants.defaultCharDelayMs,
                    bundleID: textBundleID
                )),
                recordedDelayMs: delay
            ))
            if let lastTimestamp { lastStepEmitTimestamp = lastTimestamp }
            textBuffer = ""
            textStartTimestamp = nil
            textBundleID = nil
        }

        func handleAppTransition(newBundleID: String?, appName: String?) {
            guard let newBundleID, !newBundleID.isEmpty else { return }
            if let prev = lastBundleID, prev != newBundleID {
                flushTextBuffer()
                if LyreConstants.knownOverlayBundleIDs.contains(newBundleID) {
                    steps.append(MacroStep(
                        kind: .waitForOverlay(WaitForOverlayStep(bundleID: newBundleID, appName: appName)),
                        timeoutMs: 2000
                    ))
                } else {
                    steps.append(MacroStep(
                        kind: .waitForApp(WaitForAppStep(bundleID: newBundleID, appName: appName)),
                        timeoutMs: 3000
                    ))
                }
            }
            lastBundleID = newBundleID
        }

        for event in events {
            switch event {
            case let .click(ts, button, clickCount, mods, target):
                flushTextBuffer()
                handleAppTransition(newBundleID: target.bundleID, appName: target.appName)
                let delay = gapMs(at: ts)
                lastScrollTime = nil
                lastTimestamp = ts
                lastStepEmitTimestamp = ts

                if let menuPath = target.menuPath, !menuPath.isEmpty {
                    steps.append(MacroStep(
                        kind: .menuSelect(MenuSelectStep(
                            bundleID: target.bundleID,
                            appName: target.appName,
                            menuPath: menuPath
                        )),
                        recordedDelayMs: delay
                    ))
                } else {
                    steps.append(MacroStep(
                        kind: .click(ClickStep(
                            button: button,
                            clickCount: clickCount,
                            modifiers: mods,
                            actionSemantics: .click,
                            target: target
                        )),
                        recordedDelayMs: delay
                    ))
                }

            case let .menuSelect(ts, bundleID, appName, menuPath):
                flushTextBuffer()
                handleAppTransition(newBundleID: bundleID, appName: appName)
                let delay = gapMs(at: ts)
                lastScrollTime = nil
                lastTimestamp = ts
                lastStepEmitTimestamp = ts
                steps.append(MacroStep(
                    kind: .menuSelect(MenuSelectStep(
                        bundleID: bundleID,
                        appName: appName,
                        menuPath: menuPath
                    )),
                    recordedDelayMs: delay
                ))

            case let .drag(ts, button, from, to, durationMs):
                flushTextBuffer()
                handleAppTransition(newBundleID: from.bundleID, appName: from.appName)
                let delay = gapMs(at: ts)
                lastScrollTime = nil
                lastTimestamp = ts
                lastStepEmitTimestamp = ts
                steps.append(MacroStep(
                    kind: .drag(DragStep(
                        from: from,
                        to: to,
                        button: button,
                        durationMs: durationMs
                    )),
                    recordedDelayMs: delay
                ))

            case let .scroll(ts, dx, dy, target):
                flushTextBuffer()
                if let target {
                    handleAppTransition(newBundleID: target.bundleID, appName: target.appName)
                }
                let delay = gapMs(at: ts)
                lastTimestamp = ts
                lastStepEmitTimestamp = ts
                if let prevScroll = lastScrollTime,
                   ts - prevScroll <= scrollCoalesceWindowSeconds,
                   let lastIdx = steps.indices.last,
                   case .scroll(var prev) = steps[lastIdx].kind {
                    prev.deltaX += dx
                    prev.deltaY += dy
                    steps[lastIdx].kind = .scroll(prev)
                } else {
                    steps.append(MacroStep(
                        kind: .scroll(ScrollStep(deltaX: dx, deltaY: dy, target: target)),
                        recordedDelayMs: delay
                    ))
                }
                lastScrollTime = ts

            case let .keyDown(ts, keyCode, mods, chars, isAutorepeat, isSecure, bundleID, appName):
                lastScrollTime = nil

                // Preserve autorepeat Backspace so held deletes edit preceding text cleanly.
                if isAutorepeat && keyCode != 51 {
                    continue
                }

                if keyCode == 51 && mods.isEmpty {
                    if !textBuffer.isEmpty && (bundleID == nil || textBundleID == bundleID) {
                        textBuffer.removeLast()
                        lastTimestamp = ts
                        continue
                    }
                    if isAutorepeat {
                        continue
                    }
                }

                if isSecure && isPlainPrintable(keyCode: keyCode, modifiers: mods, characters: chars) {
                    flushTextBuffer()
                    lastTimestamp = ts
                    continue
                }

                let hasCommandChord = mods.contains(.command) || mods.contains(.control) || mods.contains(.option)
                let isSpecialKey = isDiscreteSpecialKey(keyCode: keyCode)

                if hasCommandChord || isSpecialKey {
                    flushTextBuffer()
                    handleAppTransition(newBundleID: bundleID, appName: appName)
                    let delay = gapMs(at: ts)

                    let overlayHint = inferOverlayHint(keyCode: keyCode, modifiers: mods)
                    let label = formatKeyLabel(keyCode: keyCode, modifiers: mods, characters: chars)
                    steps.append(MacroStep(
                        kind: .keyShortcut(KeyShortcutStep(
                            keyCode: keyCode,
                            modifiers: mods,
                            label: label,
                            overlayHint: overlayHint,
                            bundleID: bundleID
                        )),
                        recordedDelayMs: delay
                    ))

                    if let hint = overlayHint {
                        steps.append(MacroStep(
                            kind: .waitForOverlay(WaitForOverlayStep(
                                bundleID: hint.expectedBundleID,
                                appName: hint.appName
                            )),
                            timeoutMs: 2000
                        ))
                        lastBundleID = hint.expectedBundleID
                    }
                    lastTimestamp = ts
                    lastStepEmitTimestamp = ts
                } else if let chars, !chars.isEmpty, isPrintableString(chars) {
                    if let bundleID, let textBundleID, bundleID != textBundleID {
                        flushTextBuffer()
                    }
                    if textBuffer.isEmpty {
                        handleAppTransition(newBundleID: bundleID, appName: appName)
                        textBundleID = bundleID
                        textStartTimestamp = ts
                    } else if let prev = lastTimestamp, ts - prev > idleAnnotateThresholdSeconds {
                        flushTextBuffer()
                        textBundleID = bundleID
                        textStartTimestamp = ts
                    }
                    textBuffer.append(chars)
                    lastTimestamp = ts
                }
            }
        }

        flushTextBuffer()
        return deduplicateAdjacentOverlayWaits(steps)
    }

    /// Magic Bridge: suggests locking a System Flow to one app when every step targets that app.
    public static func suggestAppLock(for steps: [MacroStep]) -> AppLockSuggestion? {
        var bundleCounts: [String: Int] = [:]
        var appNames: [String: String] = [:]
        for step in steps {
            let bid: String?
            let name: String?
            switch step.kind {
            case .click(let c):
                bid = c.target.bundleID
                name = c.target.appName
            case .menuSelect(let m):
                bid = m.bundleID
                name = m.appName
            case .drag(let d):
                bid = d.from.bundleID
                name = d.from.appName
            case .scroll(let s):
                bid = s.target?.bundleID
                name = s.target?.appName
            case .keyShortcut(let k):
                bid = k.bundleID
                name = nil
            case .textBlock(let t):
                bid = t.bundleID
                name = nil
            case .waitForApp, .waitForOverlay, .waitForElement, .delay, .humanCheckpoint, .openAppOrURL:
                bid = nil
                name = nil
            }
            if let bid, !bid.isEmpty {
                bundleCounts[bid, default: 0] += 1
                if let name, !name.isEmpty { appNames[bid] = name }
            }
        }
        guard bundleCounts.count == 1, let (bid, count) = bundleCounts.first else { return nil }
        if LyreConstants.knownOverlayBundleIDs.contains(bid) { return nil }
        return AppLockSuggestion(bundleID: bid, appName: appNames[bid] ?? bid, stepCount: count)
    }

    private func deduplicateAdjacentOverlayWaits(_ steps: [MacroStep]) -> [MacroStep] {
        var out: [MacroStep] = []
        for step in steps {
            if case .waitForOverlay(let w) = step.kind,
               case .waitForOverlay(let prev)? = out.last?.kind,
               prev.bundleID == w.bundleID {
                continue
            }
            out.append(step)
        }
        return out
    }

    private func isDiscreteSpecialKey(keyCode: UInt16) -> Bool {
        let special: Set<UInt16> = [36, 48, 51, 53, 76, 115, 116, 117, 119, 121, 123, 124, 125, 126]
        return special.contains(keyCode)
    }

    private func isPlainPrintable(keyCode: UInt16, modifiers: [KeyModifier], characters: String?) -> Bool {
        guard !modifiers.contains(.command), !modifiers.contains(.control), !modifiers.contains(.option) else {
            return false
        }
        guard !isDiscreteSpecialKey(keyCode: keyCode), let characters else { return false }
        return isPrintableString(characters)
    }

    private func isPrintableString(_ s: String) -> Bool {
        !s.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
        }
    }

    private func inferOverlayHint(keyCode: UInt16, modifiers: [KeyModifier]) -> OverlayHint? {
        if keyCode == 49 && modifiers == [.command] {
            return OverlayHint(
                expectedBundleID: "com.raycast.macos",
                appName: "Raycast",
                abortIfAlreadyVisible: true,
                fallbackOpenURL: "raycast://"
            )
        }
        return nil
    }

    public func formatKeyLabel(keyCode: UInt16, modifiers: [KeyModifier], characters: String?) -> String {
        let modPrefix = modifiers.sorted { $0.sortOrder < $1.sortOrder }.map(\.symbol).joined()
        let keyName: String
        switch keyCode {
        case 36, 76: keyName = "⏎"
        case 48: keyName = "⇥"
        case 49: keyName = "Space"
        case 51: keyName = "⌫"
        case 53: keyName = "Esc"
        case 117: keyName = "⌦"
        case 123: keyName = "←"
        case 124: keyName = "→"
        case 125: keyName = "↓"
        case 126: keyName = "↑"
        default:
            if let characters, !characters.isEmpty, isPrintableString(characters) {
                keyName = characters.uppercased()
            } else {
                keyName = "Key(\(keyCode))"
            }
        }
        return "\(modPrefix)\(keyName)"
    }
}
