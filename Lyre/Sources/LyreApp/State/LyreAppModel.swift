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

    lazy var hudController = RecordingHUDController(model: self)
    lazy var rippleOverlay = RippleOverlayController()
    lazy var paletteController = PalettePanelController(model: self)
    lazy var onboardingController = OnboardingWindowController(model: self)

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

    init() {
        recorder.onLiveEvent = { [weak self] info in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.liveRawCount = info.rawCount
                self.liveStepCount = info.stepCount
                self.liveAppChain = info.appChain
                self.secureInputPaused = info.isSecureInput
                self.isRecordingPaused = info.isPaused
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
        hotkeys.onTrigger = { [weak self] action in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch action {
                case .openPalette:
                    self.paletteController.toggle()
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

    func startRecording() {
        refreshPermissionsOnly()
        if !axTrusted || needsRelaunchForInput {
            onboardingController.show()
            return
        }
        paletteController.hide()
        lockSuggestion = nil
        liveRawCount = 0
        liveStepCount = 0
        liveAppChain = []
        rippleCounter = 0
        secureInputPaused = false
        isRecordingPaused = false
        hotkeys.setSuspended(true)

        if recorder.start() {
            isRecording = true
            hudController.show()
            // Never call orderOut on NSApp.windows; it breaks SwiftUI MenuBarExtra popover state.
            NSApp.deactivate()
            setMessage("Watching… double-Esc, ⌃⌥⌘., or Stop.", isSnag: false)
        } else {
            hotkeys.setSuspended(false)
            setMessage("Couldn't start watching — check Accessibility.", isSnag: true)
        }
    }

    func togglePauseRecording() {
        guard isRecording else { return }
        let next = !isRecordingPaused
        isRecordingPaused = next
        recorder.setPaused(next)
    }

    func undoLastRecordedStep() {
        guard isRecording else { return }
        recorder.undoLastStep()
    }

    func stopRecording(trimTrailingEscape: Bool = false) {
        guard isRecording else { return }
        let steps = recorder.stopAndBuildSteps(trimTrailingEscape: trimTrailingEscape)
        isRecording = false
        isRecordingPaused = false
        hudController.hide()
        hotkeys.setSuspended(false)

        guard !steps.isEmpty else {
            setMessage("Nothing captured.", isSnag: false)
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
            } catch {
                setMessage(error.localizedDescription, isSnag: true)
            }
        }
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

    func play(_ macro: LyreMacro) {
        hotkeys.setSuspended(true)
        isReplaying = true
        setMessage("Replaying \(macro.name)…", isSnag: false)
        Task {
            defer {
                isReplaying = false
                hotkeys.setSuspended(false)
            }
            do {
                try await playback.run(macro)
                try? await store.recordRunResult(id: macro.id, succeeded: true)
                sounds.play(.done, choice: preferences.soundChoice(for: .done), enabled: preferences.soundsEnabled)
                setMessage("Done.", isSnag: false)
            } catch let err as PlaybackError {
                // Safety pauses aren't broken moves; avoid incrementing failureCount.
                switch err {
                case .overlayAlreadyOpen, .aborted:
                    break
                default:
                    try? await store.recordRunResult(id: macro.id, succeeded: false)
                }
                setMessage(err.localizedDescription, isSnag: true)
            } catch {
                try? await store.recordRunResult(id: macro.id, succeeded: false)
                setMessage(error.localizedDescription, isSnag: true)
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
