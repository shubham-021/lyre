import AppKit
import ApplicationServices
import LyreCore
import SwiftUI

@MainActor
final class LyreAppModel: ObservableObject {
    @Published var axTrusted = false
    @Published var listenTrusted = false
    @Published var isRecording = false
    @Published var isRecordingPaused = false
    @Published var recordingStartedAt: Date?
    @Published var recordingPausedAt: Date?
    @Published var recordingAccumulatedPause: TimeInterval = 0
    @Published var isReplaying = false
    @Published var liveStepCount = 0
    @Published var liveRawCount = 0
    @Published var liveAppChain: [String] = []
    @Published var secureInputPaused = false
    @Published var macros: [LyreMacro] = []
    @Published var lastMessage: String?
    @Published var lastIsSnag = false
    @Published var lockSuggestion: AppLockSuggestion?
    @Published var soundWarnings: [SoundEvent: String] = [:]
    @Published var lastSavedMacroID: UUID?

    let preferences = AppPreferences()
    let sounds = SoundManager()

    private let store = MacroStore()
    private let recorder = RecorderEngine()
    private let playback = PlaybackEngine()
    private let hotkeys = HotkeyManager()
    private var snagResetTask: Task<Void, Never>?
    private var rippleCounter = 0
    private var lastLiveSequence: UInt64 = 0
    private var rippleWindowNumbers: Set<Int> = []
    private var dryRunWindowNumbers: Set<Int> = []

    lazy var hudController = RecordingHUDController(model: self)
    lazy var rippleOverlay: RippleOverlayController = {
        let controller = RippleOverlayController()
        controller.onWindowNumbersChanged = { [weak self] numbers in
            guard let self else { return }
            self.rippleWindowNumbers = numbers
            self.syncIgnoredWindowNumbers()
        }
        return controller
    }()
    lazy var paletteController = PalettePanelController(model: self)
    lazy var onboardingController = OnboardingWindowController(model: self)
    lazy var studioController = StudioWindowController(model: self)
    lazy var textPromptController = TextPromptPanelController(model: self)
    lazy var overlayAlertController = OverlayAlertPanelController(model: self)
    lazy var snagNoticeController = SnagNoticePanelController()
    private var reopenStudioAfterRecording = false
    lazy var dryRunOverlay: DryRunOverlayController = {
        let controller = DryRunOverlayController()
        controller.onWindowNumbersChanged = { [weak self] numbers in
            guard let self else { return }
            self.dryRunWindowNumbers = numbers
            self.syncIgnoredWindowNumbers()
        }
        return controller
    }()

    var onDismissPopover: (() -> Void)?

    @Published var retargetRevision = 0

    func dismissPopover() {
        onDismissPopover?()
    }

    /// Mid-session Accessibility toggles flip `AXIsProcessTrusted` immediately while leaving
    /// `CGPreflightListenEventAccess` stale until the process relaunches.
    var needsRelaunchForInput: Bool {
        axTrusted && !listenTrusted
    }

    var mascotState: MascotState {
        if lastIsSnag { return .snag }
        if isRecording { return (isRecordingPaused || secureInputPaused) ? .paused : .watching }
        if isReplaying { return .replaying }
        return .idle
    }

    var statusLabel: String {
        if isRecording {
            if secureInputPaused { return "Password Guard" }
            return isRecordingPaused ? "Paused" : "Watching"
        }
        if isReplaying { return "Replaying" }
        if needsRelaunchForInput { return "Relaunch Needed" }
        return axTrusted ? "Ready" : "Needs Access"
    }

    private func syncIgnoredWindowNumbers() {
        recorder.setIgnoredWindowNumbers(rippleWindowNumbers.union(dryRunWindowNumbers))
    }

    private func syncPauseClock(at now: Date = Date()) {
        let shouldPause = isRecordingPaused || secureInputPaused
        if shouldPause {
            if recordingPausedAt == nil {
                recordingPausedAt = now
            }
        } else if let pausedAt = recordingPausedAt {
            recordingAccumulatedPause += max(0, now.timeIntervalSince(pausedAt))
            recordingPausedAt = nil
        }
    }

    func recordingElapsedSeconds(at now: Date) -> TimeInterval {
        guard let start = recordingStartedAt else { return 0 }
        let reference = recordingPausedAt ?? now
        return max(0, reference.timeIntervalSince(start) - recordingAccumulatedPause)
    }

    init() {
        recorder.onLiveEvent = { [weak self] info in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                guard info.sequence == 0 || info.sequence >= self.lastLiveSequence else { return }
                if info.sequence > 0 {
                    self.lastLiveSequence = info.sequence
                }
                self.liveRawCount = info.rawCount
                self.liveStepCount = info.stepCount
                self.liveAppChain = info.appChain
                self.secureInputPaused = info.isSecureInput
                self.isRecordingPaused = info.isPaused
                self.syncPauseClock()
                if let pt = info.ripplePoint, let label = info.rippleLabel {
                    self.rippleCounter += 1
                    self.rippleOverlay.showRipple(number: self.rippleCounter, label: label, atQuartzPoint: pt)
                    self.sounds.play(.captured, choice: self.preferences.soundChoice(for: .captured), enabled: self.preferences.soundsEnabled)
                }
            }
        }
        recorder.onStopShortcut = { [weak self] trimEsc in
            Task { @MainActor [weak self] in
                self?.stopRecording(trimTrailingEscape: trimEsc)
            }
        }

        hotkeys.install()
        reconfigureHotkeys()
        hotkeys.onTrigger = { [weak self] action in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch action {
                case .openPalette:
                    self.paletteController.toggle()
                case .toggleRecording:
                    self.toggleRecordingFromShortcut()
                case .runMacro(let id):
                    if let m = self.macros.first(where: { $0.id == id }) {
                        self.play(m)
                    }
                }
            }
        }

        refreshPermissionsAndMacros()

        if !preferences.hasCompletedOnboarding || !axTrusted || needsRelaunchForInput {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.onboardingController.show()
            }
        }
    }

    func refreshPermissionsAndMacros() {
        axTrusted = AXIsProcessTrusted()
        listenTrusted = CGPreflightListenEventAccess()
        Task {
            if let loaded = try? await store.loadAll() {
                macros = loaded
                reconfigureHotkeys()
            }
        }
    }

    func refreshPermissionsOnly() {
        axTrusted = AXIsProcessTrusted()
        listenTrusted = CGPreflightListenEventAccess()
    }

    func reconfigureHotkeys() {
        hotkeys.configure(macros: macros, paletteHotkey: preferences.paletteHotkey)
    }

    func setPaletteHotkey(_ binding: HotkeyBinding?) {
        preferences.paletteHotkey = binding
        reconfigureHotkeys()
    }

    func paletteConflicts(for candidate: HotkeyBinding) -> [HotkeyConflict] {
        HotkeyConflictChecker.conflicts(
            for: candidate,
            existingMacros: macros,
            paletteHotkey: nil,
            checkAppMenuBar: false
        )
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let escaped = bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        process.arguments = ["-c", "sleep 0.35; open -n '\(escaped)'"]
        try? process.run()
        NSApp.terminate(nil)
    }

    func showOnboarding() {
        onboardingController.show()
    }

    func openPalette() {
        paletteController.toggle()
    }

    func openStudio(selecting macroID: UUID? = nil) {
        paletteController.hide(restoreFocus: false)
        studioController.show(selecting: macroID)
    }

    func openStepEditor(macroID: UUID) {
        openStudio(selecting: macroID)
    }

    func macroHotkeyConflicts(for candidate: HotkeyBinding, excluding macroID: UUID?, targetBundleID: String?) -> [HotkeyConflict] {
        HotkeyConflictChecker.conflicts(
            for: candidate,
            excludingMacroID: macroID,
            existingMacros: macros,
            paletteHotkey: preferences.paletteHotkey,
            targetAppBundleID: targetBundleID,
            checkAppMenuBar: targetBundleID != nil
        )
    }

    func saveMacro(_ macro: LyreMacro) {
        if let idx = macros.firstIndex(where: { $0.id == macro.id }) {
            macros[idx] = macro
        }
        reconfigureHotkeys()
        Task {
            do {
                try await store.save(macro)
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    func duplicateMacro(id: UUID, openInEditor: Bool = false) {
        Task {
            do {
                let copy = try await store.duplicate(id: id)
                let loaded = try await store.loadAll()
                macros = loaded
                reconfigureHotkeys()
                setMessage("Duplicated \"\(copy.name)\".", isSnag: false)
                if openInEditor {
                    studioController.show(selecting: copy.id)
                }
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    func startRetarget(macroID: UUID, stepID: UUID) {
        refreshPermissionsOnly()
        guard axTrusted && !needsRelaunchForInput else {
            onboardingController.show()
            return
        }
        hotkeys.setSuspended(true)
        studioController.showRetargetBanner { [weak self] in
            self?.cancelRetarget(macroID: macroID)
        }
        let excluded = studioController.retargetBannerQuartzFrame.map { [$0] } ?? []
        let started = recorder.startSingleClickCapture(
            excludedQuartzFrames: excluded,
            onCaptured: { [weak self] newTarget in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.hotkeys.setSuspended(false)
                    do {
                        _ = try await self.store.retargetStep(macroID: macroID, stepID: stepID, newTarget: newTarget)
                        let loaded = try await self.store.loadAll()
                        self.macros = loaded
                        self.retargetRevision += 1
                        self.sounds.play(.captured, choice: self.preferences.soundChoice(for: .captured), enabled: self.preferences.soundsEnabled)
                        self.setMessage("Updated step target.", isSnag: false)
                    } catch {
                        self.setMessage(error.localizedDescription, isSnag: true)
                    }
                    self.studioController.hideRetargetBanner(reopenMacroID: macroID)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.cancelRetarget(macroID: macroID)
                }
            }
        )
        if !started {
            hotkeys.setSuspended(false)
            studioController.hideRetargetBanner(reopenMacroID: macroID)
            snagNoticeController.show(message: "Couldn't start target picker — check Accessibility.", severity: .vermilion)
        }
    }

    func cancelRetarget(macroID: UUID) {
        recorder.cancelCapture()
        hotkeys.setSuspended(false)
        studioController.hideRetargetBanner(reopenMacroID: macroID)
    }

    func dryRun(_ macro: LyreMacro) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let targets = await self.playback.previewDryRun(macro)
            self.dryRunOverlay.play(macroName: macro.name, targets: targets)
        }
    }

    func runSilentProbe(_ macro: LyreMacro) async -> Result<Void, Error> {
        hotkeys.setSuspended(true)
        defer { hotkeys.setSuspended(false) }
        do {
            try await playback.run(macro, options: PlaybackOptions(forceSilentProbe: true))
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func startRecording(reopenStudioAfter: Bool = false) {
        refreshPermissionsOnly()
        if !axTrusted || needsRelaunchForInput {
            onboardingController.show()
            return
        }
        reopenStudioAfterRecording = reopenStudioAfter || studioController.isVisible
        if studioController.isVisible {
            studioController.hideForRecording()
        }
        paletteController.hide()
        lockSuggestion = nil
        liveRawCount = 0
        liveStepCount = 0
        liveAppChain = []
        rippleCounter = 0
        lastLiveSequence = 0
        secureInputPaused = false
        isRecordingPaused = false
        recordingPausedAt = nil
        recordingAccumulatedPause = 0
        hotkeys.setSuspended(true)

        if recorder.start() {
            isRecording = true
            recordingStartedAt = Date()
            hudController.show()
            dismissPopover()
            NSApp.deactivate()
            setMessage("Watching… double-Esc, ⌃⌥⌘., or Stop.", isSnag: false)
        } else {
            hotkeys.setSuspended(false)
            if reopenStudioAfterRecording {
                reopenStudioAfterRecording = false
                studioController.show()
            }
            setMessage("Couldn't start watching — check Accessibility.", isSnag: true)
        }
    }

    func togglePauseRecording() {
        guard isRecording else { return }
        let next = !isRecordingPaused
        isRecordingPaused = next
        syncPauseClock()
        recorder.setPaused(next)
    }

    func undoLastRecordedStep() {
        guard isRecording else { return }
        recorder.undoLastStep()
    }

    func toggleRecordingFromShortcut() {
        if isRecording {
            stopRecording()
        } else if !isReplaying {
            startRecording()
        }
    }

    func resetRecording() {
        guard isRecording else { return }
        isRecordingPaused = false
        secureInputPaused = false
        liveRawCount = 0
        liveStepCount = 0
        liveAppChain = []
        rippleCounter = 0
        lockSuggestion = nil
        recordingStartedAt = Date()
        recordingPausedAt = nil
        recordingAccumulatedPause = 0
        recorder.resetCapturedSteps()
        setMessage("Recording reset — start again.", isSnag: false)
    }

    func discardRecording() {
        guard isRecording else { return }
        _ = recorder.stopAndBuildSteps(trimTrailingEscape: false)
        let shouldReopenStudio = finishRecordingSession()
        setMessage("Recording discarded.", isSnag: false)
        if shouldReopenStudio {
            studioController.show()
        }
    }

    func stopRecording(trimTrailingEscape: Bool = false) {
        guard isRecording else { return }
        let steps = recorder.stopAndBuildSteps(trimTrailingEscape: trimTrailingEscape)
        let shouldReopenStudio = finishRecordingSession()

        guard !steps.isEmpty else {
            setMessage("Nothing captured.", isSnag: false)
            if shouldReopenStudio {
                studioController.show()
            }
            return
        }

        let macro = LyreMacro(name: "Move \(macros.count + 1)", steps: steps)
        lastSavedMacroID = macro.id
        lockSuggestion = EventCoalescer.suggestAppLock(for: steps)
        Task {
            do {
                try await store.save(macro)
                let loaded = try await store.loadAll()
                macros = loaded
                reconfigureHotkeys()
                sounds.play(.done, choice: preferences.soundChoice(for: .done), enabled: preferences.soundsEnabled)
                setMessage("\(steps.count) move\(steps.count == 1 ? "" : "s") learned.", isSnag: false)
                if shouldReopenStudio {
                    studioController.show(selecting: macro.id)
                }
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    private func finishRecordingSession() -> Bool {
        let shouldReopenStudio = reopenStudioAfterRecording
        reopenStudioAfterRecording = false
        isRecording = false
        isRecordingPaused = false
        secureInputPaused = false
        recordingStartedAt = nil
        recordingPausedAt = nil
        recordingAccumulatedPause = 0
        liveRawCount = 0
        liveStepCount = 0
        liveAppChain = []
        rippleCounter = 0
        hudController.hide()
        hotkeys.setSuspended(false)
        return shouldReopenStudio
    }

    func lockLastMacro(to suggestion: AppLockSuggestion) {
        guard let id = lastSavedMacroID, var m = macros.first(where: { $0.id == id }) else { return }
        m.scope.kind = .appAction
        m.scope.lockedBundleID = suggestion.bundleID
        m.scope.lockedAppName = suggestion.appName
        lockSuggestion = nil
        Task {
            try? await store.save(m)
            refreshPermissionsAndMacros()
            setMessage("Locked to \(suggestion.appName).", isSnag: false)
        }
    }

    func renameMacro(id: UUID, to rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var m = macros.first(where: { $0.id == id }) else { return }
        guard m.name != trimmed else { return }
        m.name = trimmed
        m.updatedAt = Date()
        if let idx = macros.firstIndex(where: { $0.id == id }) {
            macros[idx] = m
        }
        Task {
            do {
                try await store.save(m)
                let loaded = try await store.loadAll()
                macros = loaded
                reconfigureHotkeys()
                setMessage("Renamed to \"\(trimmed)\".", isSnag: false)
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    func toggleTimingMode(id: UUID) {
        guard var m = macros.first(where: { $0.id == id }) else { return }
        m.execution.timingMode = m.execution.timingMode == .smart ? .recorded : .smart
        let modeLabel = m.execution.timingMode == .recorded ? "Exact recorded timing" : "Smart Speed"
        Task {
            try? await store.save(m)
            if let loaded = try? await store.loadAll() {
                macros = loaded
            }
            setMessage("\(m.name): \(modeLabel).", isSnag: false)
        }
    }

    func deleteMacro(id: UUID) {
        if lastSavedMacroID == id {
            lastSavedMacroID = nil
            lockSuggestion = nil
        }
        Task {
            do {
                try await store.delete(id: id)
                let loaded = try await store.loadAll()
                macros = loaded
                reconfigureHotkeys()
                setMessage("Deleted move.", isSnag: false)
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    func clearAllMacros() {
        lastSavedMacroID = nil
        lockSuggestion = nil
        Task {
            do {
                try await store.deleteAll()
                macros = []
                reconfigureHotkeys()
                setMessage("Cleared all moves.", isSnag: false)
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
    }

    func play(
        _ macro: LyreMacro,
        bypassPrompt: Bool = false,
        allowAlreadyOpenOverlay: Bool = false,
        textOverrides: [UUID: String] = [:],
        targetPreviousApp: NSRunningApplication? = nil
    ) {
        let prevApp = targetPreviousApp ?? {
            let fm = NSWorkspace.shared.frontmostApplication
            return fm?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : fm
        }()

        // Prompt before Step 1 fires so opening overlays like Raycast isn't dismissed by focusing Lyre's box.
        if !bypassPrompt && macro.hasPromptBeforeRun {
            textPromptController.show(macro: macro, previousApp: prevApp)
            return
        }

        hotkeys.setSuspended(true)
        isReplaying = true
        setMessage("Replaying \(macro.name)…", isSnag: false)
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.isReplaying = false
                self.hotkeys.setSuspended(false)
            }
            do {
                let options = PlaybackOptions(
                    allowAlreadyOpenOverlay: allowAlreadyOpenOverlay,
                    textOverrides: textOverrides
                )
                try await self.playback.run(macro, options: options)
                try? await self.store.recordRunResult(id: macro.id, succeeded: true)
                if let loaded = try? await self.store.loadAll() { self.macros = loaded }
                self.sounds.play(.done, choice: self.preferences.soundChoice(for: .done), enabled: self.preferences.soundsEnabled)
                self.setMessage("Done.", isSnag: false)
            } catch let err as PlaybackError {
                switch err {
                case .overlayAlreadyOpen(let appName, _):
                    self.setMessage(err.localizedDescription, isSnag: true)
                    self.overlayAlertController.show(
                        macro: macro,
                        appName: appName,
                        textOverrides: textOverrides,
                        previousApp: prevApp
                    )
                case .aborted(let reason):
                    self.setMessage(err.localizedDescription, isSnag: true)
                    let duration = (reason == .killSwitchDoubleEsc || reason == .killSwitchChord) ? 2.2 : 3.8
                    self.snagNoticeController.show(
                        message: err.localizedDescription,
                        severity: .amber,
                        durationSeconds: duration
                    )
                default:
                    try? await self.store.recordRunResult(id: macro.id, succeeded: false)
                    if let loaded = try? await self.store.loadAll() { self.macros = loaded }
                    self.setMessage(err.localizedDescription, isSnag: true)
                    self.snagNoticeController.show(
                        message: err.localizedDescription,
                        severity: .vermilion,
                        actionLabel: "Edit",
                        durationSeconds: 5.5
                    ) { [weak self] in
                        self?.openStepEditor(macroID: macro.id)
                    }
                }
            } catch {
                try? await self.store.recordRunResult(id: macro.id, succeeded: false)
                if let loaded = try? await self.store.loadAll() { self.macros = loaded }
                self.setMessage(error.localizedDescription, isSnag: true)
                self.snagNoticeController.show(
                    message: error.localizedDescription,
                    severity: .vermilion,
                    actionLabel: "Edit",
                    durationSeconds: 5.5
                ) { [weak self] in
                    self?.openStepEditor(macroID: macro.id)
                }
            }
        }
    }

    func setSystemSound(_ name: String, for event: SoundEvent) {
        let old = preferences.soundChoice(for: event)
        if old.source == .customFile {
            sounds.removeCustomFile(named: old.customFileName)
        }
        let choice = SoundChoice.system(name)
        preferences.setSoundChoice(choice, for: event)
        soundWarnings[event] = nil
        sounds.playPreview(choice)
    }

    func uploadCustomSound(for event: SoundEvent) {
        let old = preferences.soundChoice(for: event)
        guard let result = sounds.importCustomSound(for: event, replacing: old.customFileName) else {
            return
        }
        preferences.setSoundChoice(result.choice, for: event)
        soundWarnings[event] = result.warning
        sounds.playPreview(result.choice)
    }

    func previewSound(for event: SoundEvent) {
        sounds.playPreview(preferences.soundChoice(for: event))
    }

    private func setMessage(_ text: String, isSnag: Bool) {
        lastMessage = text
        lastIsSnag = isSnag
        snagResetTask?.cancel()
        if isSnag {
            sounds.play(.snag, choice: preferences.soundChoice(for: .snag), enabled: preferences.soundsEnabled)
            snagResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                self?.lastIsSnag = false
            }
        }
    }
}
