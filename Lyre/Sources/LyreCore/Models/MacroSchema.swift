import CoreGraphics
import Foundation

public enum LyreConstants {
    public static let syntheticEventTag: Int64 = 0x4C59_5245
    public static let currentSchemaVersion: Int = 1
    public static let recordHotkey = HotkeyBinding(keyCode: 47, modifiers: [.control, .option, .command])

    public static let knownOverlayBundleIDs: Set<String> = [
        "com.raycast.macos",
        "com.apple.Spotlight",
        "com.runningwithcrayons.Alfred",
    ]

    public static let defaultCharDelayMs: Int = 8
    /// Budget to wait for physically held modifiers to release (measured up to 373ms).
    public static let modifierReleaseTimeoutMs: Int = 600
    /// Minimum AX depth walk (Electron/Discord controls sit at depth 17–32).
    public static let defaultAXMaxDepth: Int = 60
    public static let defaultAXMaxNodes: Int = 3500
    public static let defaultAXMessagingTimeoutSeconds: Float = 0.75
}

// MARK: - Root Macro

public struct LyreMacro: Codable, Identifiable, Sendable, Equatable {
    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var scope: MacroScope
    public var trigger: MacroTrigger
    public var execution: ExecutionConfig
    public var health: MacroHealth
    public var steps: [MacroStep]
    public var createdAt: Date
    public var updatedAt: Date

    public var promptableTextSteps: [(index: Int, step: MacroStep, text: TextBlockStep)] {
        steps.enumerated().compactMap { idx, step in
            guard case .textBlock(let t) = step.kind, t.promptBeforeRun else { return nil }
            return (idx, step, t)
        }
    }

    public var hasPromptBeforeRun: Bool {
        steps.contains { step in
            if case .textBlock(let t) = step.kind { return t.promptBeforeRun }
            return false
        }
    }

    public var hasVisibleClickTargets: Bool {
        steps.contains { step in
            switch step.kind {
            case .click(let c):
                return !c.target.isOverlay && c.target.menuPath == nil
            case .drag(let d):
                return !d.from.isOverlay
            default:
                return false
            }
        }
    }

    public init(
        schemaVersion: Int = LyreConstants.currentSchemaVersion,
        id: UUID = UUID(),
        name: String,
        scope: MacroScope = MacroScope(),
        trigger: MacroTrigger = MacroTrigger(),
        execution: ExecutionConfig = ExecutionConfig(),
        health: MacroHealth = MacroHealth(),
        steps: [MacroStep] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.scope = scope
        self.trigger = trigger
        self.execution = execution
        self.health = health
        self.steps = steps
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct MacroScope: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case appAction
        case systemFlow
    }

    public enum MissingAppPolicy: String, Codable, Sendable {
        case notify
        case launch
        case abort
    }

    public var kind: Kind
    public var lockedBundleID: String?
    public var lockedAppName: String?
    public var missingAppPolicy: MissingAppPolicy
    public var windowRule: WindowRule

    public init(
        kind: Kind = .systemFlow,
        lockedBundleID: String? = nil,
        lockedAppName: String? = nil,
        missingAppPolicy: MissingAppPolicy = .launch,
        windowRule: WindowRule = WindowRule()
    ) {
        self.kind = kind
        self.lockedBundleID = lockedBundleID
        self.lockedAppName = lockedAppName
        self.missingAppPolicy = missingAppPolicy
        self.windowRule = windowRule
    }
}

public struct WindowRule: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        case frontmost
        case any
        case titleContains
        case titleRegex
    }

    public var mode: Mode
    public var value: String?
    /// When true, abort cleanly if the window title rule fails (prevents firing in wrong tab/channel).
    public var strictGuard: Bool

    public init(mode: Mode = .frontmost, value: String? = nil, strictGuard: Bool = false) {
        self.mode = mode
        self.value = value
        self.strictGuard = strictGuard
    }
}

public struct MacroTrigger: Codable, Sendable, Equatable {
    public var hotkey: HotkeyBinding?
    public var showInPalette: Bool

    public init(hotkey: HotkeyBinding? = nil, showInPalette: Bool = true) {
        self.hotkey = hotkey
        self.showInPalette = showInPalette
    }
}

public struct HotkeyBinding: Codable, Sendable, Equatable, Hashable {
    public var keyCode: UInt16
    public var modifiers: [KeyModifier]

    public init(keyCode: UInt16, modifiers: [KeyModifier]) {
        self.keyCode = keyCode
        self.modifiers = Array(Set(modifiers)).sorted { $0.sortOrder < $1.sortOrder }
    }
}

public enum KeyModifier: String, Codable, Sendable, Equatable, Hashable {
    case control
    case option
    case shift
    case command

    public var sortOrder: Int {
        switch self {
        case .control: return 0
        case .option: return 1
        case .shift: return 2
        case .command: return 3
        }
    }

    public var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    public var cgFlag: CGEventFlags {
        switch self {
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .command: return .maskCommand
        }
    }

    public static func from(cgFlags: CGEventFlags) -> [KeyModifier] {
        var out: [KeyModifier] = []
        if cgFlags.contains(.maskControl) { out.append(.control) }
        if cgFlags.contains(.maskAlternate) { out.append(.option) }
        if cgFlags.contains(.maskShift) { out.append(.shift) }
        if cgFlags.contains(.maskCommand) { out.append(.command) }
        return out
    }
}

public struct ExecutionConfig: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        case foreground
        case silent // Human label for background AX execution
    }

    public enum TimingMode: String, Codable, Sendable {
        case smart
        case recorded
    }

    public var mode: Mode
    public var timingMode: TimingMode
    public var silentVerdict: SilentModeVerdict
    public var restoreCursor: Bool
    public var restorePreviousApp: Bool
    public var privacyExcludeThumbnails: Bool

    public init(
        mode: Mode = .foreground,
        timingMode: TimingMode = .smart,
        silentVerdict: SilentModeVerdict = SilentModeVerdict(),
        restoreCursor: Bool = true,
        restorePreviousApp: Bool = true,
        privacyExcludeThumbnails: Bool = false
    ) {
        self.mode = mode
        self.timingMode = timingMode
        self.silentVerdict = silentVerdict
        self.restoreCursor = restoreCursor
        self.restorePreviousApp = restorePreviousApp
        self.privacyExcludeThumbnails = privacyExcludeThumbnails
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(Mode.self, forKey: .mode)
        timingMode = try c.decodeIfPresent(TimingMode.self, forKey: .timingMode) ?? .smart
        silentVerdict = try c.decode(SilentModeVerdict.self, forKey: .silentVerdict)
        restoreCursor = try c.decode(Bool.self, forKey: .restoreCursor)
        restorePreviousApp = try c.decode(Bool.self, forKey: .restorePreviousApp)
        privacyExcludeThumbnails = try c.decode(Bool.self, forKey: .privacyExcludeThumbnails)
    }
}

public struct SilentModeVerdict: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case untested
        case working
        case failed
        case ineligible
    }

    public var state: State
    public var reason: String?
    public var verifiedAt: Date?

    public init(state: State = .untested, reason: String? = nil, verifiedAt: Date? = nil) {
        self.state = state
        self.reason = reason
        self.verifiedAt = verifiedAt
    }
}

public struct MacroHealth: Codable, Sendable, Equatable {
    public var lastRunAt: Date?
    public var lastSucceededAt: Date?
    public var failureCount: Int
    public var createdDisplayLayoutHash: String?

    public init(
        lastRunAt: Date? = nil,
        lastSucceededAt: Date? = nil,
        failureCount: Int = 0,
        createdDisplayLayoutHash: String? = nil
    ) {
        self.lastRunAt = lastRunAt
        self.lastSucceededAt = lastSucceededAt
        self.failureCount = failureCount
        self.createdDisplayLayoutHash = createdDisplayLayoutHash
    }
}

// MARK: - Steps

public struct MacroStep: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var kind: StepKind
    public var timeoutMs: Int
    public var recordedDelayMs: Int?
    public var note: String?

    public init(
        id: UUID = UUID(),
        kind: StepKind,
        timeoutMs: Int = 1500,
        recordedDelayMs: Int? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.timeoutMs = timeoutMs
        self.recordedDelayMs = recordedDelayMs
        self.note = note
    }

    /// Avoids leaking internal macOS accessibility terminology in UI copy.
    public var userFriendlyLabel: String {
        switch kind {
        case .click(let c):
            let name = c.target.displayLabel
            if c.target.menuPath != nil { return "Menu: \(name)" }
            if c.target.ax != nil { return "Smart Lock: \(name)" }
            return "Pinned Spot: \(name)"
        case .menuSelect(let m):
            return "Menu: \(m.menuPath.joined(separator: " → "))"
        case .keyShortcut(let k):
            return "Press \(k.label)"
        case .textBlock(let t):
            return t.isSecret ? "Type ••••••" : "Type \"\(t.value)\""
        case .scroll:
            return "Scroll"
        case .drag:
            return "Drag"
        case .openAppOrURL(let o):
            return "Open \(o.displayName)"
        case .waitForApp(let w):
            return "Wait for \(w.appName ?? w.bundleID)"
        case .waitForOverlay(let w):
            return "Wait for \(w.appName ?? w.bundleID)"
        case .waitForElement(let w):
            return "Wait for \(w.target.displayLabel)"
        case .delay(let d):
            return "Wait \(d.milliseconds)ms"
        case .humanCheckpoint(let h):
            return "Pause for me: \(h.prompt)"
        }
    }
}

public enum StepKind: Codable, Sendable, Equatable {
    case click(ClickStep)
    case menuSelect(MenuSelectStep)
    case keyShortcut(KeyShortcutStep)
    case textBlock(TextBlockStep)
    case scroll(ScrollStep)
    case drag(DragStep)
    case openAppOrURL(OpenAppOrURLStep)
    case waitForApp(WaitForAppStep)
    case waitForOverlay(WaitForOverlayStep)
    case waitForElement(WaitForElementStep)
    case delay(DelayStep)
    case humanCheckpoint(HumanCheckpointStep)
}

public enum MouseButtonType: String, Codable, Sendable, Equatable {
    case left
    case right
    case middle
}

public enum ActionSemantics: String, Codable, Sendable, Equatable {
    case click
    case press
    /// Only allowed when `kAXValueAttribute` parses to a true bool/0/1.
    case ensureOn
    case ensureOff
}

public struct ClickStep: Codable, Sendable, Equatable {
    public var button: MouseButtonType
    public var clickCount: Int
    public var modifiers: [KeyModifier]
    public var actionSemantics: ActionSemantics
    public var target: TargetFingerprint

    public init(
        button: MouseButtonType = .left,
        clickCount: Int = 1,
        modifiers: [KeyModifier] = [],
        actionSemantics: ActionSemantics = .click,
        target: TargetFingerprint
    ) {
        self.button = button
        self.clickCount = clickCount
        self.modifiers = modifiers
        self.actionSemantics = actionSemantics
        self.target = target
    }
}

public struct MenuSelectStep: Codable, Sendable, Equatable {
    public var bundleID: String
    public var appName: String?
    public var menuPath: [String]

    public init(bundleID: String, appName: String? = nil, menuPath: [String]) {
        self.bundleID = bundleID
        self.appName = appName
        self.menuPath = menuPath
    }
}

public struct KeyShortcutStep: Codable, Sendable, Equatable {
    public var keyCode: UInt16
    public var modifiers: [KeyModifier]
    public var label: String
    public var overlayHint: OverlayHint?
    public var bundleID: String?

    public init(
        keyCode: UInt16,
        modifiers: [KeyModifier],
        label: String,
        overlayHint: OverlayHint? = nil,
        bundleID: String? = nil
    ) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
        self.overlayHint = overlayHint
        self.bundleID = bundleID
    }
}

public struct OverlayHint: Codable, Sendable, Equatable {
    public var expectedBundleID: String
    public var appName: String
    /// Abort cleanly instead of skipping into an unknown overlay state.
    public var abortIfAlreadyVisible: Bool
    public var fallbackOpenURL: String?

    public init(
        expectedBundleID: String,
        appName: String,
        abortIfAlreadyVisible: Bool = true,
        fallbackOpenURL: String? = nil
    ) {
        self.expectedBundleID = expectedBundleID
        self.appName = appName
        self.abortIfAlreadyVisible = abortIfAlreadyVisible
        self.fallbackOpenURL = fallbackOpenURL
    }
}

public struct TextBlockStep: Codable, Sendable, Equatable {
    public enum InputMethod: String, Codable, Sendable, Equatable {
        /// Never modifies the user's clipboard.
        case unicodeEvents
    }

    public var value: String
    public var isSecret: Bool
    public var inputMethod: InputMethod
    public var charDelayMs: Int
    public var bundleID: String?
    public var promptBeforeRun: Bool

    public init(
        value: String,
        isSecret: Bool = false,
        inputMethod: InputMethod = .unicodeEvents,
        charDelayMs: Int = LyreConstants.defaultCharDelayMs,
        bundleID: String? = nil,
        promptBeforeRun: Bool = false
    ) {
        self.value = value
        self.isSecret = isSecret
        self.inputMethod = inputMethod
        self.charDelayMs = charDelayMs
        self.bundleID = bundleID
        self.promptBeforeRun = promptBeforeRun
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = try c.decode(String.self, forKey: .value)
        isSecret = try c.decode(Bool.self, forKey: .isSecret)
        inputMethod = try c.decode(InputMethod.self, forKey: .inputMethod)
        charDelayMs = try c.decode(Int.self, forKey: .charDelayMs)
        bundleID = try c.decodeIfPresent(String.self, forKey: .bundleID)
        promptBeforeRun = try c.decodeIfPresent(Bool.self, forKey: .promptBeforeRun) ?? false
    }
}

public struct ScrollStep: Codable, Sendable, Equatable {
    public var deltaX: Double
    public var deltaY: Double
    public var target: TargetFingerprint?

    public init(deltaX: Double, deltaY: Double, target: TargetFingerprint? = nil) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.target = target
    }
}

public struct DragStep: Codable, Sendable, Equatable {
    public var from: TargetFingerprint
    public var to: TargetFingerprint
    public var button: MouseButtonType
    public var durationMs: Int

    public init(from: TargetFingerprint, to: TargetFingerprint, button: MouseButtonType = .left, durationMs: Int = 200) {
        self.from = from
        self.to = to
        self.button = button
        self.durationMs = durationMs
    }
}

public struct OpenAppOrURLStep: Codable, Sendable, Equatable {
    public var bundleID: String?
    public var urlString: String?
    public var displayName: String

    public init(bundleID: String? = nil, urlString: String? = nil, displayName: String) {
        self.bundleID = bundleID
        self.urlString = urlString
        self.displayName = displayName
    }
}

public struct WaitForAppStep: Codable, Sendable, Equatable {
    public var bundleID: String
    public var appName: String?

    public init(bundleID: String, appName: String? = nil) {
        self.bundleID = bundleID
        self.appName = appName
    }
}

public struct WaitForOverlayStep: Codable, Sendable, Equatable {
    public var bundleID: String
    public var appName: String?

    public init(bundleID: String, appName: String? = nil) {
        self.bundleID = bundleID
        self.appName = appName
    }
}

public struct WaitForElementStep: Codable, Sendable, Equatable {
    public var target: TargetFingerprint

    public init(target: TargetFingerprint) {
        self.target = target
    }
}

public struct DelayStep: Codable, Sendable, Equatable {
    public var milliseconds: Int

    public init(milliseconds: Int) {
        self.milliseconds = milliseconds
    }
}

public struct HumanCheckpointStep: Codable, Sendable, Equatable {
    public var prompt: String

    public init(prompt: String = "Check this step, then press Enter to continue") {
        self.prompt = prompt
    }
}

// MARK: - Target Fingerprint (3-Tier Schema, Tier 2 Reserved for v1.1)

public struct TargetFingerprint: Codable, Sendable, Equatable {
    public var bundleID: String
    public var appName: String?
    public var isOverlay: Bool
    public var windowTitleAtRecord: String?
    public var menuPath: [String]?
    public var ax: AXFingerprint?
    /// Reserved for v1.1 Visual/OCR fallback (avoids Screen Recording permission in v1).
    public var visual: VisualFingerprint?
    public var pinned: PinnedSpot

    public init(
        bundleID: String,
        appName: String? = nil,
        isOverlay: Bool = false,
        windowTitleAtRecord: String? = nil,
        menuPath: [String]? = nil,
        ax: AXFingerprint? = nil,
        visual: VisualFingerprint? = nil,
        pinned: PinnedSpot
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.isOverlay = isOverlay
        self.windowTitleAtRecord = windowTitleAtRecord
        self.menuPath = menuPath
        self.ax = ax
        self.visual = visual
        self.pinned = pinned
    }

    public var displayLabel: String {
        if let menuPath, !menuPath.isEmpty {
            return menuPath.joined(separator: " → ")
        }
        if let ax, let label = ax.semanticLabel, !label.isEmpty {
            return "\"\(label)\""
        }
        if let appName, !appName.isEmpty {
            return "\(appName) spot"
        }
        return "spot"
    }
}

public struct AXFingerprint: Codable, Sendable, Equatable {
    public var role: String
    public var subrole: String?
    public var title: String?
    /// Electron/Discord often place control labels in `description` while leaving `title` nil.
    public var descriptionText: String?
    public var identifier: String?
    /// Populated only when `kAXValueAttribute` parses as a true bool/0/1 (Electron often returns "").
    public var booleanValue: Bool?
    public var ancestorPath: [String]
    public var siblingIndex: Int?
    public var anchor: AnchorElement?
    public var requiresManualAX: Bool
    public var requiresEnhancedUI: Bool
    /// Informational only; apps frequently advertise `AXPress` on non-working controls.
    public var observedActions: [String]

    public init(
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        descriptionText: String? = nil,
        identifier: String? = nil,
        booleanValue: Bool? = nil,
        ancestorPath: [String] = [],
        siblingIndex: Int? = nil,
        anchor: AnchorElement? = nil,
        requiresManualAX: Bool = false,
        requiresEnhancedUI: Bool = false,
        observedActions: [String] = []
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.descriptionText = descriptionText
        self.identifier = identifier
        self.booleanValue = booleanValue
        self.ancestorPath = ancestorPath
        self.siblingIndex = siblingIndex
        self.anchor = anchor
        self.requiresManualAX = requiresManualAX
        self.requiresEnhancedUI = requiresEnhancedUI
        self.observedActions = observedActions
    }

    public var semanticLabel: String? {
        if let title, !title.isEmpty { return title }
        if let descriptionText, !descriptionText.isEmpty { return descriptionText }
        return nil
    }
}

public struct AnchorElement: Codable, Sendable, Equatable {
    public enum Relation: String, Codable, Sendable, Equatable {
        case sameRow
        case sameContainer
    }

    public var role: String
    public var text: String
    public var relation: Relation

    public init(role: String, text: String, relation: Relation = .sameRow) {
        self.role = role
        self.text = text
        self.relation = relation
    }
}

public struct VisualFingerprint: Codable, Sendable, Equatable {
    public var patchRef: String?
    public var ocrText: String?
    public var isPreHoverCapture: Bool

    public init(patchRef: String? = nil, ocrText: String? = nil, isPreHoverCapture: Bool = true) {
        self.patchRef = patchRef
        self.ocrText = ocrText
        self.isPreHoverCapture = isPreHoverCapture
    }
}

public enum AnchorEdge: String, Codable, Sendable, Equatable, CaseIterable {
    case topLeft
    case topCenter
    case topRight
    case centerLeft
    case center
    case centerRight
    case bottomLeft
    case bottomCenter
    case bottomRight
}

public struct PinnedSpot: Codable, Sendable, Equatable {
    public var anchorEdge: AnchorEdge
    public var offsetX: Double
    public var offsetY: Double
    public var normalizedX: Double
    public var normalizedY: Double
    public var recordedWindowWidth: Double
    public var recordedWindowHeight: Double

    public init(
        anchorEdge: AnchorEdge,
        offsetX: Double,
        offsetY: Double,
        normalizedX: Double,
        normalizedY: Double,
        recordedWindowWidth: Double,
        recordedWindowHeight: Double
    ) {
        self.anchorEdge = anchorEdge
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
        self.recordedWindowWidth = recordedWindowWidth
        self.recordedWindowHeight = recordedWindowHeight
    }
}
