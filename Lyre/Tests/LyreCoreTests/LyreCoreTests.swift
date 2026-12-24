import CoreGraphics
import Foundation
import LyreCore
import XCTest

final class LyreCoreTests: XCTestCase {

    func testRaycastOverlayPinsTopEdgeAcrossExpansion() {
        let compactBar = CGRect(x: 360, y: 130, width: 750, height: 64)
        let expandedBar = CGRect(x: 100, y: 200, width: 750, height: 475)

        let leftClick = CGPoint(x: 560, y: 162)
        let leftSpot = TargetGeometry.makePinnedSpot(screenPoint: leftClick, windowFrame: compactBar, isOverlay: true)
        XCTAssertEqual(leftSpot.anchorEdge, .topLeft)
        let resolvedLeft = TargetGeometry.resolveScreenPoint(for: leftSpot, in: expandedBar)
        XCTAssertEqual(resolvedLeft.x, 300, accuracy: 0.5)
        XCTAssertEqual(resolvedLeft.y, 232, accuracy: 0.5)

        let centerClick = CGPoint(x: 735, y: 162)
        let centerSpot = TargetGeometry.makePinnedSpot(screenPoint: centerClick, windowFrame: compactBar, isOverlay: true)
        XCTAssertEqual(centerSpot.anchorEdge, .topCenter)
        let resolvedCenter = TargetGeometry.resolveScreenPoint(for: centerSpot, in: expandedBar)
        XCTAssertEqual(resolvedCenter.x, 475, accuracy: 0.5)
        XCTAssertEqual(resolvedCenter.y, 232, accuracy: 0.5)
    }

    func testStandardWindowTopRightAnchorPreservedOnResize() {
        let original = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let resized = CGRect(x: 50, y: 80, width: 1400, height: 900)
        let topRightBtn = CGPoint(x: 960, y: 30)

        let spot = TargetGeometry.makePinnedSpot(screenPoint: topRightBtn, windowFrame: original, isOverlay: false)
        XCTAssertEqual(spot.anchorEdge, .topRight)

        let resolved = TargetGeometry.resolveScreenPoint(for: spot, in: resized)
        XCTAssertEqual(resolved.x, 1410, accuracy: 0.5)
        XCTAssertEqual(resolved.y, 110, accuracy: 0.5)
    }

    func testPinnedSpotClampsInsideWindowBounds() {
        let tiny = CGRect(x: 10, y: 20, width: 100, height: 60)
        let spot = PinnedSpot(
            anchorEdge: .topLeft,
            offsetX: 500,
            offsetY: -50,
            normalizedX: 0.9,
            normalizedY: 0.1,
            recordedWindowWidth: 800,
            recordedWindowHeight: 600
        )
        let pt = TargetGeometry.resolveScreenPoint(for: spot, in: tiny)
        XCTAssertEqual(pt.x, 109, accuracy: 0.01)
        XCTAssertEqual(pt.y, 21, accuracy: 0.01)
    }

    func testCoalescesCmdSpaceRaycastTypingAndSeparatesTab() {
        let coalescer = EventCoalescer()
        let raycastTarget = TargetFingerprint(
            bundleID: "com.raycast.macos",
            appName: "Raycast",
            isOverlay: true,
            ax: AXFingerprint(role: "AXTextField", descriptionText: "Search for apps or commands…"),
            pinned: PinnedSpot(anchorEdge: .topCenter, offsetX: 0, offsetY: 32, normalizedX: 0.5, normalizedY: 0.5, recordedWindowWidth: 750, recordedWindowHeight: 64)
        )

        let events: [RecordedRawEvent] = [
            .keyDown(timestamp: 1.0, keyCode: 49, modifiers: [.command], characters: " ", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Terminal", appName: "Terminal"),
            .click(timestamp: 1.3, button: .left, clickCount: 1, modifiers: [], target: raycastTarget),
            .keyDown(timestamp: 1.4, keyCode: 4, modifiers: [], characters: "h", isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
            .keyDown(timestamp: 1.45, keyCode: 34, modifiers: [], characters: "i", isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
            .keyDown(timestamp: 1.5, keyCode: 48, modifiers: [], characters: "\t", isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
            .keyDown(timestamp: 1.6, keyCode: 16, modifiers: [], characters: "y", isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
        ]

        let steps = coalescer.coalesce(events)
        XCTAssertEqual(steps.count, 6)

        guard case .keyShortcut(let ks) = steps[0].kind else { return XCTFail("Expected keyShortcut at 0") }
        XCTAssertEqual(ks.label, "⌘Space")
        XCTAssertEqual(ks.overlayHint?.expectedBundleID, "com.raycast.macos")
        XCTAssertEqual(ks.overlayHint?.abortIfAlreadyVisible, true)

        guard case .waitForOverlay(let wait) = steps[1].kind else { return XCTFail("Expected waitForOverlay at 1") }
        XCTAssertEqual(wait.bundleID, "com.raycast.macos")

        guard case .click = steps[2].kind else { return XCTFail("Expected click at 2") }

        guard case .textBlock(let t1) = steps[3].kind else { return XCTFail("Expected textBlock at 3") }
        XCTAssertEqual(t1.value, "hi")
        XCTAssertEqual(t1.inputMethod, .unicodeEvents)

        // Tab must stay separate from textBlock because overlays like Raycast bind Tab to commands.
        guard case .keyShortcut(let tab) = steps[4].kind else { return XCTFail("Expected Tab keyShortcut at 4") }
        XCTAssertEqual(tab.keyCode, 48)

        guard case .textBlock(let t2) = steps[5].kind else { return XCTFail("Expected textBlock at 5") }
        XCTAssertEqual(t2.value, "y")
    }

    func testFoldsAutorepeatBackspacesAndSkipsSecureInput() {
        let coalescer = EventCoalescer()
        let events: [RecordedRawEvent] = [
            .keyDown(timestamp: 1.0, keyCode: 0, modifiers: [], characters: "a", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.1, keyCode: 0, modifiers: [], characters: "a", isAutorepeat: true, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.2, keyCode: 11, modifiers: [], characters: "b", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.3, keyCode: 51, modifiers: [], characters: nil, isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.4, keyCode: 8, modifiers: [], characters: "c", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.5, keyCode: 1, modifiers: [], characters: "s", isAutorepeat: false, isSecureInput: true, bundleID: "com.apple.Notes", appName: "Notes"),
            .keyDown(timestamp: 1.6, keyCode: 1, modifiers: [], characters: "z", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.Notes", appName: "Notes"),
        ]

        let steps = coalescer.coalesce(events)
        XCTAssertEqual(steps.count, 2)
        if case .textBlock(let first) = steps[0].kind, case .textBlock(let second) = steps[1].kind {
            XCTAssertEqual(first.value, "ac")
            XCTAssertEqual(second.value, "z")
            XCTAssertFalse(second.isSecret)
        } else {
            XCTFail("Expected two textBlocks, got \(steps)")
        }
    }

    func testMagicBridgeSuggestsAppLockOnlyForSingleNonOverlayApp() {
        let discordTarget = TargetFingerprint(
            bundleID: "com.hnc.Discord",
            appName: "Discord",
            ax: AXFingerprint(role: "AXCheckBox", descriptionText: "Mute"),
            pinned: PinnedSpot(anchorEdge: .bottomLeft, offsetX: 40, offsetY: -30, normalizedX: 0.1, normalizedY: 0.9, recordedWindowWidth: 1200, recordedWindowHeight: 800)
        )
        let raycastTarget = TargetFingerprint(
            bundleID: "com.raycast.macos",
            appName: "Raycast",
            isOverlay: true,
            pinned: PinnedSpot(anchorEdge: .topCenter, offsetX: 0, offsetY: 32, normalizedX: 0.5, normalizedY: 0.5, recordedWindowWidth: 750, recordedWindowHeight: 64)
        )

        let singleDiscord = [MacroStep(kind: .click(ClickStep(target: discordTarget)))]
        let suggestion = EventCoalescer.suggestAppLock(for: singleDiscord)
        XCTAssertEqual(suggestion?.bundleID, "com.hnc.Discord")
        XCTAssertEqual(suggestion?.appName, "Discord")

        let onlyRaycast = [MacroStep(kind: .click(ClickStep(target: raycastTarget)))]
        XCTAssertNil(EventCoalescer.suggestAppLock(for: onlyRaycast))

        let mixed = [
            MacroStep(kind: .click(ClickStep(target: discordTarget))),
            MacroStep(kind: .click(ClickStep(target: raycastTarget))),
        ]
        XCTAssertNil(EventCoalescer.suggestAppLock(for: mixed))
    }

    func testStrictBooleanValueRejectsEmptyString() {
        XCTAssertNil(AXHelpers.strictBooleanValue(from: ""))
        XCTAssertNil(AXHelpers.strictBooleanValue(from: "muted"))
        XCTAssertNil(AXHelpers.strictBooleanValue(from: nil))
        XCTAssertEqual(AXHelpers.strictBooleanValue(from: true), true)
        XCTAssertEqual(AXHelpers.strictBooleanValue(from: false), false)
        XCTAssertEqual(AXHelpers.strictBooleanValue(from: NSNumber(value: 1)), true)
        XCTAssertEqual(AXHelpers.strictBooleanValue(from: NSNumber(value: 0)), false)
        XCTAssertNil(AXHelpers.strictBooleanValue(from: NSNumber(value: 42)))
    }

    func testAXFingerprintSemanticLabelFallsBackToDescription() {
        let discordMute = AXFingerprint(role: "AXCheckBox", title: nil, descriptionText: "Mute")
        XCTAssertEqual(discordMute.semanticLabel, "Mute")
    }

    // MARK: - MacroStore Persistence & Self-Heal Retarget

    func testMacroStoreSaveLoadRetargetAndFutureSchemaGuard() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lyre-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = MacroStore(baseDirectory: tmp)

        let origTarget = TargetFingerprint(
            bundleID: "com.hnc.Discord",
            appName: "Discord",
            ax: AXFingerprint(role: "AXButton", descriptionText: "Inbox"),
            pinned: PinnedSpot(anchorEdge: .topRight, offsetX: -40, offsetY: 20, normalizedX: 0.9, normalizedY: 0.03, recordedWindowWidth: 1200, recordedWindowHeight: 800)
        )
        let step = MacroStep(kind: .click(ClickStep(target: origTarget)))
        let macro = LyreMacro(name: "Click Inbox", steps: [step])

        try await store.save(macro)
        let loaded = try await store.load(id: macro.id)
        XCTAssertEqual(loaded.name, "Click Inbox")
        XCTAssertEqual(loaded.steps.count, 1)

        let newTarget = TargetFingerprint(
            bundleID: "com.hnc.Discord",
            appName: "Discord",
            ax: AXFingerprint(role: "AXButton", descriptionText: "Notifications"),
            pinned: origTarget.pinned
        )
        let healed = try await store.retargetStep(macroID: macro.id, stepID: step.id, newTarget: newTarget)
        if case .click(let c) = healed.steps[0].kind {
            XCTAssertEqual(c.target.ax?.semanticLabel, "Notifications")
        } else {
            XCTFail("Expected click step")
        }

        let futureID = UUID()
        let futureURL = tmp.appendingPathComponent("macros/\(futureID.uuidString).json")
        try Data("{\"schemaVersion\": 99}".utf8).write(to: futureURL)
        do {
            _ = try await store.load(id: futureID)
            XCTFail("Expected unsupportedSchemaVersion error")
        } catch MacroStoreError.unsupportedSchemaVersion(let v) {
            XCTAssertEqual(v, 99)
        }
    }

    // MARK: - Hotkey Conflict Checker & InputLedger

    func testHotkeyConflictCheckerDetectsSystemAndDuplicateMacros() {
        let cmdC = HotkeyBinding(keyCode: 8, modifiers: [.command])
        let optShiftD = HotkeyBinding(keyCode: 2, modifiers: [.option, .shift])
        let existing = LyreMacro(name: "My Move", trigger: MacroTrigger(hotkey: optShiftD))

        let sysConflicts = HotkeyConflictChecker.conflicts(
            for: cmdC,
            existingMacros: [existing],
            checkAppMenuBar: false
        )
        XCTAssertTrue(sysConflicts.contains { $0.source == .systemShortcut })

        let dupConflicts = HotkeyConflictChecker.conflicts(
            for: optShiftD,
            existingMacros: [existing],
            checkAppMenuBar: false
        )
        XCTAssertTrue(dupConflicts.contains { $0.source == .lyreMacro })
    }

    func testInputLedgerTracksAndDrainsHeldInputs() {
        let ledger = InputLedger()
        ledger.keyDown(56)
        ledger.keyDown(58)
        ledger.keyUp(56)
        ledger.mouseDown(.left)

        let drained = ledger.drain()
        XCTAssertEqual(drained.keys, [58])
        XCTAssertEqual(drained.buttons, [.left])

        let second = ledger.drain()
        XCTAssertTrue(second.keys.isEmpty)
        XCTAssertTrue(second.buttons.isEmpty)
    }

    func testSmartLockRejectsWebAreaAndUnlabeledGroups() {
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXWebArea", title: "Discord")))
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXScrollArea", title: "Page")))
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXWindow", title: "Main")))
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXRow", title: "Play Sound A Play Sound B")))
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXCell", title: "Cell")))
        XCTAssertFalse(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXGroup", title: nil, descriptionText: nil)))
        XCTAssertTrue(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXGroup", descriptionText: "Submit")))
        XCTAssertTrue(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXCheckBox", descriptionText: "Mute")))
        XCTAssertTrue(TargetResolver.isSmartLockEligible(ax: AXFingerprint(role: "AXRadioButton", title: "Tab 1")))
    }

    func testPickSmallestContainingIndexDrillsPastRowIntoButton() {
        let rowFrame = CGRect(x: 100, y: 200, width: 450, height: 60)
        let leftSound = CGRect(x: 105, y: 204, width: 140, height: 52)
        let middleSound = CGRect(x: 255, y: 204, width: 140, height: 52)
        let clickPt = CGPoint(x: 160, y: 230)

        let candidates: [(isInteractive: Bool, isContainer: Bool, frame: CGRect)] = [
            (false, true, rowFrame),
            (true, false, leftSound),
            (true, false, middleSound),
        ]
        XCTAssertEqual(TargetResolver.pickSmallestContainingIndex(candidates: candidates, point: clickPt), 1)
        XCTAssertNil(TargetResolver.pickSmallestContainingIndex(candidates: candidates, point: CGPoint(x: 250, y: 230)))
    }

    func testTrimTrailingEscRemovesLeakedFirstEscOnly() {
        let events: [RecordedRawEvent] = [
            .keyDown(timestamp: 1.0, keyCode: 49, modifiers: [.command], characters: " ", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.finder", appName: "Finder"),
            .keyDown(timestamp: 1.2, keyCode: 8, modifiers: [], characters: "c", isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
            .keyDown(timestamp: 1.5, keyCode: 53, modifiers: [], characters: nil, isAutorepeat: false, isSecureInput: false, bundleID: "com.raycast.macos", appName: "Raycast"),
        ]
        let trimmed = RecorderEngine.trimTrailingEsc(from: events)
        XCTAssertEqual(trimmed.count, 2)
        XCTAssertEqual(RecorderEngine.trimTrailingEsc(from: trimmed).count, 2)
    }

    func testMacroStoreDeleteAndDeleteAll() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lyre-del-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = MacroStore(baseDirectory: tmp)

        let m1 = LyreMacro(name: "One")
        let m2 = LyreMacro(name: "Two")
        try await store.save(m1)
        try await store.save(m2)
        let initial = try await store.loadAll()
        XCTAssertEqual(initial.count, 2)

        try await store.delete(id: m1.id)
        let afterOne = try await store.loadAll()
        XCTAssertEqual(afterOne.map(\.id), [m2.id])

        try await store.deleteAll()
        let afterAll = try await store.loadAll()
        XCTAssertTrue(afterAll.isEmpty)
    }

    func testRecordedStepTimingAndSmartVsRecordedDelay() {
        let coalescer = EventCoalescer()
        let tgt = TargetFingerprint(
            bundleID: "com.apple.finder",
            appName: "Finder",
            pinned: PinnedSpot(anchorEdge: .topLeft, offsetX: 50, offsetY: 50, normalizedX: 0.1, normalizedY: 0.1, recordedWindowWidth: 800, recordedWindowHeight: 600)
        )
        let events: [RecordedRawEvent] = [
            .click(timestamp: 10.0, button: .left, clickCount: 1, modifiers: [], target: tgt),
            .click(timestamp: 10.45, button: .left, clickCount: 1, modifiers: [], target: tgt),
            .keyDown(timestamp: 11.2, keyCode: 4, modifiers: [], characters: "h", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.finder", appName: "Finder"),
            .keyDown(timestamp: 11.3, keyCode: 34, modifiers: [], characters: "i", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.finder", appName: "Finder"),
        ]
        let steps = coalescer.coalesce(events)
        XCTAssertEqual(steps.count, 3)
        XCTAssertNil(steps[0].recordedDelayMs)
        XCTAssertTrue(abs((steps[1].recordedDelayMs ?? -1) - 450) <= 2)
        XCTAssertTrue(abs((steps[2].recordedDelayMs ?? -1) - 750) <= 2)

        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: steps[2], previousStepWasClick: true, timingMode: .recorded), steps[2].recordedDelayMs)
        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: steps[2], previousStepWasClick: true, timingMode: .smart), 600)
        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: steps[1], previousStepWasClick: true, timingMode: .recorded), steps[1].recordedDelayMs)
        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: steps[1], previousStepWasClick: true, timingMode: .smart), 250)
    }

    func testExecutionConfigBackwardsCompatibilityWithoutTimingMode() throws {
        let oldJSON = """
        {"mode":"foreground","privacyExcludeThumbnails":false,"restoreCursor":true,"restorePreviousApp":true,"silentVerdict":{"state":"untested"}}
        """
        let decoded = try JSONDecoder().decode(ExecutionConfig.self, from: Data(oldJSON.utf8))
        XCTAssertEqual(decoded.timingMode, .smart)
    }

    func testSilentModeEligibilityFlagsOverlayAndShortcutFlows() {
        let overlayStep = MacroStep(kind: .keyShortcut(KeyShortcutStep(keyCode: 49, modifiers: [.command], label: "⌘Space")))
        let m1 = LyreMacro(name: "Overlay Flow", steps: [overlayStep])
        XCTAssertEqual(TargetResolver.evaluateSilentModeEligibility(for: m1).state, .ineligible)

        let menuStep = MacroStep(kind: .menuSelect(MenuSelectStep(bundleID: "com.apple.finder", appName: "Finder", menuPath: ["File", "New Finder Window"])))
        let m2 = LyreMacro(name: "Finder New Window", steps: [menuStep])
        XCTAssertEqual(TargetResolver.evaluateSilentModeEligibility(for: m2).state, .untested)
    }

    func testDragReplacementMatchesOriginatingClickID() {
        let tgt = TargetFingerprint(
            bundleID: "com.apple.finder",
            appName: "Finder",
            pinned: PinnedSpot(anchorEdge: .topLeft, offsetX: 10, offsetY: 10, normalizedX: 0.1, normalizedY: 0.1, recordedWindowWidth: 800, recordedWindowHeight: 600)
        )
        let id1 = UUID()
        let id2 = UUID()
        let click1 = RecordedRawEvent.click(timestamp: 1.0, button: .left, clickCount: 1, modifiers: [], target: tgt)
        let keyBetween = RecordedRawEvent.keyDown(timestamp: 1.1, keyCode: 0, modifiers: [], characters: "a", isAutorepeat: false, isSecureInput: false, bundleID: "com.apple.finder", appName: "Finder")
        var entries: [(id: UUID, event: RecordedRawEvent)] = [(id1, click1), (id2, keyBetween)]

        let drag = RecordedRawEvent.drag(timestamp: 1.3, button: .left, from: tgt, to: tgt, durationMs: 250)
        XCTAssertTrue(RecorderEngine.replaceClickEntry(id: id1, with: drag, in: &entries))
        XCTAssertEqual(entries.count, 2)
        if case .keyDown = entries[0].event, case .drag = entries[1].event {
        } else {
            XCTFail("Expected keyDown preserved and click replaced with drag, got \(entries)")
        }
        XCTAssertFalse(RecorderEngine.replaceClickEntry(id: UUID(), with: drag, in: &entries))
    }

    func testSafetyGateIgnoresScreenshotAndBordersButBlocksRealApps() {
        let pt = CGPoint(x: 500, y: 500)
        let screenRect = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let windows: [OnScreenWindowInfo] = [
            OnScreenWindowInfo(ownerPID: 100, ownerName: "Screenshot", windowNumber: 1, layer: 24, alpha: 1.0, bounds: screenRect),
            OnScreenWindowInfo(ownerPID: 101, ownerName: "borders", windowNumber: 2, layer: 0, alpha: 1.0, bounds: screenRect),
            OnScreenWindowInfo(ownerPID: 102, ownerName: "Lyre", windowNumber: 3, layer: 3, alpha: 1.0, bounds: screenRect),
            OnScreenWindowInfo(ownerPID: 103, ownerName: "Discord", windowNumber: 4, layer: 0, alpha: 1.0, bounds: screenRect),
        ]
        let lookup: (pid_t) -> String? = { pid in
            switch pid {
            case 100: return "com.apple.screencaptureui"
            case 101: return nil
            case 102: return "com.lyre.app"
            case 103: return "com.hnc.Discord"
            case 104: return "com.apple.finder"
            default: return nil
            }
        }
        XCTAssertNil(TargetResolver.blockingWindowOwner(in: windows, expectedBundleID: "com.hnc.Discord", at: pt, ownPID: 102, isOverlayTarget: false, bundleIDLookup: lookup))

        var blocked = windows
        blocked.insert(OnScreenWindowInfo(ownerPID: 104, ownerName: "Finder", windowNumber: 5, layer: 0, alpha: 1.0, bounds: screenRect), at: 1)
        XCTAssertNotNil(TargetResolver.blockingWindowOwner(in: blocked, expectedBundleID: "com.hnc.Discord", at: pt, ownPID: 102, isOverlayTarget: false, bundleIDLookup: lookup))
    }

    func testWindowVisibilityCheckRejectsParkedOffScreenWindow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let parked = CGRect(x: 1439, y: 890, width: 1200, height: 800)
        let active = CGRect(x: 20, y: 40, width: 1200, height: 800)
        XCTAssertFalse(TargetResolver.isWindowVisiblyPlaced(quartzFrame: parked, quartzScreens: [screen]))
        XCTAssertTrue(TargetResolver.isWindowVisiblyPlaced(quartzFrame: active, quartzScreens: [screen]))
    }

    func testSmartTimingPreservesPopoverWaitWhenMovingToNewSpot() {
        let tgt = TargetFingerprint(
            bundleID: "com.hnc.Discord",
            appName: "Discord",
            pinned: PinnedSpot(anchorEdge: .bottomCenter, offsetX: 100, offsetY: -200, normalizedX: 0.56, normalizedY: 0.74, recordedWindowWidth: 1200, recordedWindowHeight: 800)
        )
        let popoverClick = MacroStep(kind: .click(ClickStep(target: tgt)), recordedDelayMs: 1300)
        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: popoverClick, previousStepWasClick: true, timingMode: .smart, previousClickMovedFar: true), 1000)
        XCTAssertEqual(PlaybackEngine.computedInterStepDelayMs(step: popoverClick, previousStepWasClick: true, timingMode: .smart, previousClickMovedFar: false), 250)
    }

    func testTextBlockPromptBeforeRunBackwardsCompatAndOverrides() throws {
        let legacyJSON = """
        {"value":"notes","isSecret":false,"inputMethod":"unicodeEvents","charDelayMs":8}
        """
        let decoded = try JSONDecoder().decode(TextBlockStep.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.promptBeforeRun)
        XCTAssertEqual(decoded.value, "notes")

        let step = MacroStep(kind: .textBlock(TextBlockStep(value: "movies", promptBeforeRun: true)))
        let staticStep = MacroStep(kind: .textBlock(TextBlockStep(value: "fixed", promptBeforeRun: false)))
        let macro = LyreMacro(name: "Search", steps: [staticStep, step])
        XCTAssertTrue(macro.hasPromptBeforeRun)
        XCTAssertEqual(macro.promptableTextSteps.count, 1)
        XCTAssertEqual(macro.promptableTextSteps[0].index, 1)

        XCTAssertEqual(PlaybackEngine.resolvedText(for: step.id, defaultValue: "movies", overrides: [:]), "movies")
        XCTAssertEqual(PlaybackEngine.resolvedText(for: step.id, defaultValue: "movies", overrides: [step.id: "shows"]), "shows")
        XCTAssertEqual(PlaybackEngine.resolvedText(for: step.id, defaultValue: "movies", overrides: [step.id: ""]), "")
    }

    func testMacroStoreDuplicateClearsHotkeyAndHealth() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lyre-dup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = MacroStore(baseDirectory: tmp)

        let hk = HotkeyBinding(keyCode: 2, modifiers: [.option, .command])
        let orig = LyreMacro(
            name: "Search Movies",
            trigger: MacroTrigger(hotkey: hk),
            health: MacroHealth(lastRunAt: Date(), lastSucceededAt: Date(), failureCount: 3),
            steps: [MacroStep(kind: .textBlock(TextBlockStep(value: "movies", promptBeforeRun: true)))]
        )
        try await store.save(orig)
        let copy = try await store.duplicate(id: orig.id)

        XCTAssertNotEqual(copy.id, orig.id)
        XCTAssertEqual(copy.name, "Search Movies Copy")
        XCTAssertNil(copy.trigger.hotkey)
        XCTAssertEqual(copy.health.failureCount, 0)
        XCTAssertNil(copy.health.lastRunAt)
        XCTAssertEqual(copy.steps.count, 1)
        XCTAssertTrue(copy.hasPromptBeforeRun)
    }

    func testHasVisibleClickTargetsExcludesOverlaysMenusAndKeyboardFlows() {
        let spot = PinnedSpot(anchorEdge: .topLeft, offsetX: 10, offsetY: 10, normalizedX: 0.1, normalizedY: 0.1, recordedWindowWidth: 800, recordedWindowHeight: 600)
        let overlayClick = MacroStep(kind: .click(ClickStep(target: TargetFingerprint(bundleID: "com.raycast.macos", appName: "Raycast", isOverlay: true, pinned: spot))))
        let menuClick = MacroStep(kind: .click(ClickStep(target: TargetFingerprint(bundleID: "com.apple.finder", appName: "Finder", menuPath: ["File", "New Window"], pinned: spot))))
        let shortcut = MacroStep(kind: .keyShortcut(KeyShortcutStep(keyCode: 49, modifiers: [.command], label: "⌘Space")))
        let typing = MacroStep(kind: .textBlock(TextBlockStep(value: "calc")))
        let appClick = MacroStep(kind: .click(ClickStep(target: TargetFingerprint(bundleID: "com.hnc.Discord", appName: "Discord", pinned: spot))))

        XCTAssertFalse(LyreMacro(name: "Raycast", steps: [shortcut, overlayClick, typing]).hasVisibleClickTargets)
        XCTAssertFalse(LyreMacro(name: "Menu", steps: [menuClick]).hasVisibleClickTargets)
        XCTAssertTrue(LyreMacro(name: "Discord", steps: [appClick]).hasVisibleClickTargets)
        XCTAssertTrue(LyreMacro(name: "Mixed", steps: [shortcut, appClick]).hasVisibleClickTargets)
    }

    func testCaptureWindowHitSkipsRipplesAndFlagsOwnHUD() {
        let pt = CGPoint(x: 400, y: 200)
        let ownPID: pid_t = 500
        let ripple = OnScreenWindowInfo(ownerPID: ownPID, ownerName: "Lyre", windowNumber: 101, layer: 25, alpha: 1.0, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let hud = OnScreenWindowInfo(ownerPID: ownPID, ownerName: "Lyre", windowNumber: 102, layer: 3, alpha: 1.0, bounds: CGRect(x: 300, y: 150, width: 320, height: 64))
        let border = OnScreenWindowInfo(ownerPID: 600, ownerName: "Border", windowNumber: 103, layer: 20, alpha: 1.0, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let appWin = OnScreenWindowInfo(ownerPID: 700, ownerName: "Notes", windowNumber: 104, layer: 0, alpha: 1.0, bounds: CGRect(x: 20, y: 40, width: 1200, height: 800))
        let lookup: (pid_t) -> String? = { pid in
            switch pid {
            case 500: return "com.lyre.app"
            case 600: return nil
            case 700: return "com.apple.Notes"
            default: return nil
            }
        }

        let underRipple = TargetResolver.captureWindowHit(
            in: [ripple, border, appWin],
            at: pt,
            ownPID: ownPID,
            ignoredWindowNumbers: [101],
            bundleIDLookup: lookup
        )
        XCTAssertFalse(underRipple.isOwnWindow)
        XCTAssertEqual(underRipple.window?.windowNumber, 104)

        let onHUD = TargetResolver.captureWindowHit(
            in: [ripple, hud, border, appWin],
            at: pt,
            ownPID: ownPID,
            ignoredWindowNumbers: [101],
            bundleIDLookup: lookup
        )
        XCTAssertTrue(onHUD.isOwnWindow)
        XCTAssertEqual(onHUD.window?.windowNumber, 102)
    }

    func testReservedRecordHotkeyConflictsAndSuspendedToggle() {
        let conflicts = HotkeyConflictChecker.conflicts(
            for: LyreConstants.recordHotkey,
            existingMacros: []
        )
        XCTAssertTrue(conflicts.contains { $0.source == .systemShortcut })

        let manager = HotkeyManager()
        manager.configure(macros: [], paletteHotkey: nil)
        manager.setSuspended(true)
        manager.setSuspended(false)
    }
}
