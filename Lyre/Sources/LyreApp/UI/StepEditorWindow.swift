import AppKit
import LyreCore
import SwiftUI

@MainActor
final class StepEditorWindowController {
    private let model: LyreAppModel
    private var window: NSWindow?
    private var retargetBanner: NSPanel?
    private var currentMacroID: UUID?

    init(model: LyreAppModel) {
        self.model = model
    }

    var retargetBannerQuartzFrame: CGRect? {
        guard let panel = retargetBanner, panel.isVisible,
              let primary = NSScreen.screens.first else { return nil }
        let f = panel.frame
        return CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
    }

    func show(macroID: UUID) {
        guard model.macros.contains(where: { $0.id == macroID }) else { return }
        currentMacroID = macroID

        if let existing = window {
            let view = StepEditorView(model: model, macroID: macroID, controller: self)
            existing.contentView = NSHostingView(rootView: view)
            updateTitle(for: macroID)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = StepEditorView(model: model, macroID: macroID, controller: self)
        let hosting = NSHostingView(rootView: view)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 520, height: 460)
        win.isReleasedWhenClosed = false
        win.contentView = hosting
        win.center()
        self.window = win
        updateTitle(for: macroID)

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateTitle(for macroID: UUID) {
        guard currentMacroID == macroID else { return }
        if let macro = model.macros.first(where: { $0.id == macroID }) {
            window?.title = "Edit Move — \(macro.name)"
        }
    }

    func close() {
        hideRetargetBanner()
        window?.orderOut(nil)
        currentMacroID = nil
    }

    func showRetargetBanner(onCancel: @escaping () -> Void) {
        let hosting = NSHostingView(rootView: RetargetBannerView(onCancel: onCancel))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        if retargetBanner == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 290, height: 56),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.contentView = hosting
            self.retargetBanner = panel
        } else {
            retargetBanner?.contentView = hosting
        }

        if let panel = retargetBanner, let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.midX - panel.frame.width * 0.5, y: v.maxY - panel.frame.height - 8))
            panel.orderFrontRegardless()
        }
        window?.orderOut(nil)
        NSApp.deactivate()
    }

    func hideRetargetBanner(reopenMacroID: UUID? = nil) {
        retargetBanner?.orderOut(nil)
        if let id = reopenMacroID ?? currentMacroID, model.macros.contains(where: { $0.id == id }) {
            show(macroID: id)
        }
    }
}

private struct RetargetBannerView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background { GlassCapsuleBackground(material: .hudWindow) }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.16), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .help("Cancel (Esc)")

            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LyreTheme.accent)
                Text("Click the new spot")
                    .font(.system(size: 12.5, weight: .medium))
                LyreKeycap("Esc")
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background { GlassCapsuleBackground(material: .hudWindow) }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.16), radius: 8, y: 3)
        }
        .padding(.horizontal, 8)
        .frame(width: 290, height: 56)
    }
}

private struct StepEditorView: View {
    @ObservedObject var model: LyreAppModel
    let macroID: UUID
    let controller: StepEditorWindowController

    @State private var draft: LyreMacro?
    @State private var isCapturingHotkey = false
    @State private var hotkeyConflicts: [HotkeyConflict] = []
    @State private var keyMonitor: Any?
    @State private var confirmDelete = false
    @State private var silentProbeRunning = false
    @State private var silentProbeAwaitingVerdict = false
    @State private var silentProbeError: String?
    @State private var debouncedSaveTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let binding = draftBinding {
                editorContent(binding)
            } else {
                VStack(spacing: 10) {
                    Text("This move is no longer available.")
                        .foregroundStyle(.secondary)
                    Button("Close") { controller.close() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 520, minHeight: 460)
        .background {
            VisualEffectBackdrop(material: .windowBackground, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()
        }
        .onAppear {
            syncFromModel()
        }
        .onChange(of: model.retargetRevision) { _, _ in
            syncFromModel()
        }
        .onChange(of: model.macros.contains(where: { $0.id == macroID })) { _, exists in
            if !exists { draft = nil }
        }
        .onDisappear {
            debouncedSaveTask?.cancel()
            if let draft { model.saveMacro(draft) }
            stopHotkeyCapture()
        }
    }

    private func scheduleDebouncedSave(_ updated: LyreMacro) {
        draft = updated
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            model.saveMacro(updated)
            controller.updateTitle(for: updated.id)
        }
    }

    private var draftBinding: Binding<LyreMacro>? {
        guard draft != nil else { return nil }
        return Binding(
            get: { draft ?? LyreMacro(name: "") },
            set: { newValue in
                draft = newValue
                model.saveMacro(newValue)
                controller.updateTitle(for: newValue.id)
            }
        )
    }

    private func syncFromModel() {
        if let latest = model.macros.first(where: { $0.id == macroID }) {
            draft = latest
            if let hk = latest.trigger.hotkey {
                hotkeyConflicts = model.macroHotkeyConflicts(for: hk, excluding: latest.id, targetBundleID: latest.scope.lockedBundleID)
            } else {
                hotkeyConflicts = []
            }
        } else {
            draft = nil
        }
    }

    @ViewBuilder
    private func editorContent(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LyreMascotView(state: m.health.failureCount > 0 ? .snag : .idle, size: 26)
                TextField("Move name", text: Binding(
                    get: { macro.wrappedValue.name },
                    set: { val in
                        var copy = macro.wrappedValue
                        copy.name = val
                        scheduleDebouncedSave(copy)
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .semibold))
                .onSubmit {
                    commitName(macro)
                }

                Spacer()

                if m.health.failureCount > 0 {
                    Text("Failed \(m.health.failureCount)×")
                        .font(.caption)
                        .foregroundStyle(LyreTheme.vermilion)
                } else if m.health.lastSucceededAt != nil {
                    Text("Worked last run")
                        .font(.caption)
                        .foregroundStyle(LyreTheme.liveGreen)
                } else {
                    Text("\(m.steps.count) step\(m.steps.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    scopeAndGuardSection(macro)
                    Divider().padding(.horizontal, 20)
                    triggerAndSpeedSection(macro)
                    Divider().padding(.horizontal, 20)
                    silentModeSection(macro)
                    Divider().padding(.horizontal, 20)
                    stepsSection(macro)
                }
            }

            Divider()

            footerBar(macro)
        }
    }

    private func commitName(_ macro: Binding<LyreMacro>) {
        let trimmed = macro.wrappedValue.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            syncFromModel()
            return
        }
        var copy = macro.wrappedValue
        copy.name = trimmed
        macro.wrappedValue = copy
    }

    // MARK: - Sections

    private func scopeAndGuardSection(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        let detectedApp = dominantApp(in: m.steps)
        let lockAppName = m.scope.lockedAppName ?? detectedApp?.appName
        let lockBundleID = m.scope.lockedBundleID ?? detectedApp?.bundleID

        return VStack(alignment: .leading, spacing: 10) {
            Text("Scope & Window Guard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack {
                Toggle(isOn: Binding(
                    get: { macro.wrappedValue.scope.kind == .appAction && macro.wrappedValue.scope.lockedBundleID != nil },
                    set: { enabled in
                        var copy = macro.wrappedValue
                        if enabled, let bid = lockBundleID {
                            copy.scope.kind = .appAction
                            copy.scope.lockedBundleID = bid
                            copy.scope.lockedAppName = lockAppName ?? bid
                        } else {
                            copy.scope.kind = .systemFlow
                            copy.scope.lockedBundleID = nil
                            copy.scope.lockedAppName = nil
                        }
                        macro.wrappedValue = copy
                    }
                )) {
                    Text(lockAppName.map { "Lock to \($0)" } ?? "Lock to app")
                        .font(.callout)
                }
                .toggleStyle(.switch)
                .tint(LyreTheme.accent)
                .disabled(lockBundleID == nil && m.scope.lockedBundleID == nil)

                Spacer()

                if m.scope.kind == .appAction && m.scope.lockedBundleID != nil {
                    Picker("If closed", selection: Binding(
                        get: { macro.wrappedValue.scope.missingAppPolicy },
                        set: { val in
                            var copy = macro.wrappedValue
                            copy.scope.missingAppPolicy = val
                            macro.wrappedValue = copy
                        }
                    )) {
                        Text("Launch & wait").tag(MacroScope.MissingAppPolicy.launch)
                        Text("Notify only").tag(MacroScope.MissingAppPolicy.notify)
                        Text("Stop").tag(MacroScope.MissingAppPolicy.abort)
                    }
                    .controlSize(.small)
                    .frame(width: 190)
                }
            }

            HStack(spacing: 10) {
                Picker("Window", selection: Binding(
                    get: { macro.wrappedValue.scope.windowRule.mode == .titleContains ? WindowRule.Mode.titleContains : WindowRule.Mode.frontmost },
                    set: { mode in
                        var copy = macro.wrappedValue
                        copy.scope.windowRule.mode = mode
                        if mode == .frontmost {
                            copy.scope.windowRule.value = nil
                            copy.scope.windowRule.strictGuard = false
                        }
                        macro.wrappedValue = copy
                    }
                )) {
                    Text("Any window").tag(WindowRule.Mode.frontmost)
                    Text("Title contains").tag(WindowRule.Mode.titleContains)
                }
                .controlSize(.small)
                .frame(width: 190)

                if m.scope.windowRule.mode == .titleContains {
                    TextField("e.g. Inbox or #general", text: Binding(
                        get: { macro.wrappedValue.scope.windowRule.value ?? "" },
                        set: { val in
                            var copy = macro.wrappedValue
                            copy.scope.windowRule.value = val
                            draft = copy
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit {
                        macro.wrappedValue = draft ?? m
                    }
                    Button("Apply") {
                        macro.wrappedValue = draft ?? m
                    }
                    .controlSize(.small)
                }
                Spacer()
            }

            if m.scope.windowRule.mode == .titleContains {
                Toggle("Strict guard — stop safely if the window title doesn't match", isOn: Binding(
                    get: { macro.wrappedValue.scope.windowRule.strictGuard },
                    set: { val in
                        var copy = macro.wrappedValue
                        copy.scope.windowRule.strictGuard = val
                        macro.wrappedValue = copy
                    }
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func triggerAndSpeedSection(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        return VStack(alignment: .leading, spacing: 10) {
            Text("Shortcut & Timing")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Text("Shortcut")
                    .font(.callout)
                Spacer()
                if let hk = m.trigger.hotkey {
                    LyreKeycap(HotkeyDisplay.string(for: hk))
                } else {
                    Text("None")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Button(isCapturingHotkey ? "Press keys…" : "Record") {
                    if isCapturingHotkey {
                        stopHotkeyCapture()
                    } else {
                        startHotkeyCapture(for: macro)
                    }
                }
                .buttonStyle(.bordered)
                .tint(isCapturingHotkey ? LyreTheme.amber : nil)
                .controlSize(.small)

                if m.trigger.hotkey != nil {
                    Button("Clear") {
                        stopHotkeyCapture()
                        hotkeyConflicts = []
                        var copy = macro.wrappedValue
                        copy.trigger.hotkey = nil
                        macro.wrappedValue = copy
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            ForEach(hotkeyConflicts.indices, id: \.self) { idx in
                Text(hotkeyConflicts[idx].description)
                    .font(.caption2)
                    .foregroundStyle(LyreTheme.amber)
            }

            HStack {
                Toggle("Show in Palette", isOn: Binding(
                    get: { macro.wrappedValue.trigger.showInPalette },
                    set: { val in
                        var copy = macro.wrappedValue
                        copy.trigger.showInPalette = val
                        macro.wrappedValue = copy
                    }
                ))
                .font(.callout)
                .toggleStyle(.switch)
                .tint(LyreTheme.accent)

                Spacer()

                Picker("Timing", selection: Binding(
                    get: { macro.wrappedValue.execution.timingMode },
                    set: { val in
                        var copy = macro.wrappedValue
                        copy.execution.timingMode = val
                        macro.wrappedValue = copy
                    }
                )) {
                    Text("Smart Speed").tag(ExecutionConfig.TimingMode.smart)
                    Text("Exact Timing").tag(ExecutionConfig.TimingMode.recorded)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 220)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func silentModeSection(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        let verdict = TargetResolver.evaluateSilentModeEligibility(for: m)
        let isIneligible = verdict.state == .ineligible

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Silent Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(silentBadgeText(verdict: verdict, mode: m.execution.mode))
                    .font(.caption)
                    .foregroundStyle(silentBadgeColor(verdict: verdict, mode: m.execution.mode))
            }

            if isIneligible {
                Text(verdict.reason ?? "This move needs foreground focus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    Toggle("Run in background without switching apps", isOn: Binding(
                        get: { macro.wrappedValue.execution.mode == .silent },
                        set: { enabled in
                            var copy = macro.wrappedValue
                            copy.execution.mode = enabled ? .silent : .foreground
                            macro.wrappedValue = copy
                        }
                    ))
                    .font(.callout)
                    .toggleStyle(.switch)
                    .tint(LyreTheme.accent)
                    .disabled(m.execution.silentVerdict.state != .working)

                    Spacer()

                    Button(silentProbeRunning ? "Testing…" : "Test in Silent Mode") {
                        runProbe(macro)
                    }
                    .controlSize(.small)
                    .disabled(silentProbeRunning)
                }

                if let err = silentProbeError {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(LyreTheme.vermilion)
                }

                if silentProbeAwaitingVerdict {
                    HStack(spacing: 8) {
                        Text("Did that work without switching apps?")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(LyreTheme.amber)
                        Spacer()
                        Button("Yes, enable") {
                            silentProbeAwaitingVerdict = false
                            var copy = macro.wrappedValue
                            copy.execution.silentVerdict = SilentModeVerdict(
                                state: .working,
                                reason: "Confirmed by live test.",
                                verifiedAt: Date()
                            )
                            copy.execution.mode = .silent
                            macro.wrappedValue = copy
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(LyreTheme.accent)

                        Button("No") {
                            silentProbeAwaitingVerdict = false
                            var copy = macro.wrappedValue
                            copy.execution.silentVerdict = SilentModeVerdict(
                                state: .failed,
                                reason: "Did not trigger in background.",
                                verifiedAt: Date()
                            )
                            copy.execution.mode = .foreground
                            macro.wrappedValue = copy
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func stepsSection(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Steps (\(m.steps.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if m.hasPromptBeforeRun {
                    Label("Asks before running", systemImage: "text.cursor")
                        .font(.caption2)
                        .foregroundStyle(LyreTheme.accent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)

            if m.steps.isEmpty {
                Text("No steps remaining.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
            } else {
                ForEach(Array(m.steps.enumerated()), id: \.element.id) { idx, step in
                    if idx > 0 {
                        Divider().padding(.leading, 52).padding(.trailing, 20)
                    }
                    stepRow(macro, index: idx, step: step)
                }
            }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func stepRow(_ macro: Binding<LyreMacro>, index: Int, step: MacroStep) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.secondary.opacity(0.12), in: Circle())

                Image(systemName: stepIcon(for: step.kind))
                    .font(.system(size: 11.5))
                    .foregroundStyle(stepAccent(for: step.kind))
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(step.userFriendlyLabel)
                        .font(.callout)
                        .lineLimit(1)
                    if let meta = stepMetadata(step) {
                        Text(meta)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if index > 0 {
                    delayField(macro, index: index, step: step)
                }

                if canRetarget(step.kind) {
                    Button {
                        model.startRetarget(macroID: macro.wrappedValue.id, stepID: step.id)
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Click the new spot on screen to re-link this step")
                }

                Button {
                    moveStep(macro, from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .disabled(index == 0)
                .foregroundStyle(index == 0 ? .tertiary : .secondary)
                .help("Move up")

                Button {
                    moveStep(macro, from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .disabled(index == macro.wrappedValue.steps.count - 1)
                .foregroundStyle(index == macro.wrappedValue.steps.count - 1 ? .tertiary : .secondary)
                .help("Move down")

                Button {
                    var copy = macro.wrappedValue
                    copy.steps.remove(at: index)
                    macro.wrappedValue = copy
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help("Delete step")
            }

            if case .textBlock(let t) = step.kind {
                textBlockControls(macro, index: index, textStep: t)
                    .padding(.leading, 44)
            } else if case .delay(let d) = step.kind {
                HStack(spacing: 6) {
                    Text("Wait")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("ms", value: Binding(
                        get: { d.milliseconds },
                        set: { val in
                            var copy = macro.wrappedValue
                            copy.steps[index].kind = .delay(DelayStep(milliseconds: max(0, min(val, 30_000))))
                            macro.wrappedValue = copy
                        }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.mini)
                    .frame(width: 72)
                    Text("ms")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 44)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    private func delayField(_ macro: Binding<LyreMacro>, index: Int, step: MacroStep) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "clock")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            TextField("0", value: Binding(
                get: { step.recordedDelayMs ?? 0 },
                set: { val in
                    var copy = macro.wrappedValue
                    let clamped = max(0, min(val, 15_000))
                    copy.steps[index].recordedDelayMs = clamped > 0 ? clamped : nil
                    macro.wrappedValue = copy
                }
            ), format: .number)
            .textFieldStyle(.plain)
            .font(.caption2.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 40)
            Text("ms")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .help("Recorded wait before this step (used in Exact Timing)")
    }

    private func textBlockControls(_ macro: Binding<LyreMacro>, index: Int, textStep: TextBlockStep) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Group {
                    if textStep.isSecret {
                        SecureField("Default text", text: Binding(
                            get: { textStep.value },
                            set: { val in
                                var copy = macro.wrappedValue
                                guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
                                t.value = val
                                copy.steps[index].kind = .textBlock(t)
                                scheduleDebouncedSave(copy)
                            }
                        ))
                    } else {
                        TextField("Default text", text: Binding(
                            get: { textStep.value },
                            set: { val in
                                var copy = macro.wrappedValue
                                guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
                                t.value = val
                                copy.steps[index].kind = .textBlock(t)
                                scheduleDebouncedSave(copy)
                            }
                        ))
                    }
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)

                Toggle("Ask before running", isOn: Binding(
                    get: { textStep.promptBeforeRun },
                    set: { val in
                        updateTextStep(macro, index: index) { $0.promptBeforeRun = val }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("Show a quick box with this default pre-filled before Step 1 fires")
            }
            if textStep.promptBeforeRun {
                Text("Lyre will ask for this text before Step 1 starts. Your saved default stays unchanged.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func updateTextStep(_ macro: Binding<LyreMacro>, index: Int, mutate: (inout TextBlockStep) -> Void) {
        var copy = macro.wrappedValue
        guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
        mutate(&t)
        copy.steps[index].kind = .textBlock(t)
        macro.wrappedValue = copy
    }

    private func footerBar(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        return HStack(spacing: 8) {
            Button("Dry Run") {
                debouncedSaveTask?.cancel()
                model.saveMacro(m)
                model.dryRun(m)
            }
            .controlSize(.regular)
            .disabled(!m.hasVisibleClickTargets)
            .help(m.hasVisibleClickTargets ? "Preview where clicks will land without clicking" : "Available for moves that click open apps")

            Button("Duplicate") {
                model.duplicateMacro(id: m.id, openInEditor: true)
            }
            .controlSize(.regular)

            if confirmDelete {
                Button("Confirm Delete") {
                    confirmDelete = false
                    controller.close()
                    model.deleteMacro(id: m.id)
                }
                .foregroundStyle(LyreTheme.vermilion)
                Button("Cancel") { confirmDelete = false }
                    .foregroundStyle(.secondary)
            } else {
                Button("Delete") { confirmDelete = true }
                    .foregroundStyle(LyreTheme.vermilion)
            }

            Spacer()

            Button("Play") {
                debouncedSaveTask?.cancel()
                model.saveMacro(m)
                controller.close()
                model.play(m)
            }
            .buttonStyle(.borderedProminent)
            .tint(LyreTheme.accent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Helpers

    private func moveStep(_ macro: Binding<LyreMacro>, from: Int, to: Int) {
        var copy = macro.wrappedValue
        guard from != to, to >= 0, to < copy.steps.count else { return }
        let item = copy.steps.remove(at: from)
        copy.steps.insert(item, at: to)
        macro.wrappedValue = copy
    }

    private func canRetarget(_ kind: StepKind) -> Bool {
        switch kind {
        case .click, .waitForElement: return true
        default: return false
        }
    }

    private func stepIcon(for kind: StepKind) -> String {
        switch kind {
        case .click: return "cursorarrow.click"
        case .menuSelect: return "menucard"
        case .keyShortcut: return "command"
        case .textBlock: return "text.cursor"
        case .scroll: return "arrow.up.and.down"
        case .drag: return "hand.draw"
        case .openAppOrURL: return "arrow.up.forward.app"
        case .waitForApp, .waitForOverlay, .waitForElement: return "hourglass"
        case .delay: return "clock"
        case .humanCheckpoint: return "hand.raised"
        }
    }

    private func stepAccent(for kind: StepKind) -> Color {
        switch kind {
        case .textBlock: return LyreTheme.accent
        case .humanCheckpoint: return LyreTheme.amber
        default: return .secondary
        }
    }

    private func stepMetadata(_ step: MacroStep) -> String? {
        switch step.kind {
        case .click(let c):
            let app = c.target.appName ?? ""
            if c.target.menuPath != nil { return app.isEmpty ? "Menu" : "\(app) · Menu" }
            let kind = c.target.ax != nil ? "Smart Lock" : "Pinned Spot"
            return app.isEmpty ? kind : "\(app) · \(kind)"
        case .waitForOverlay(let w):
            return w.appName ?? w.bundleID
        case .keyShortcut(let k):
            return k.overlayHint.map { "Opens \($0.appName) (checks if already open)" }
        default:
            return nil
        }
    }

    private func dominantApp(in steps: [MacroStep]) -> (bundleID: String, appName: String)? {
        var counts: [String: (name: String, count: Int)] = [:]
        for step in steps {
            switch step.kind {
            case .click(let c) where !c.target.isOverlay:
                let cur = counts[c.target.bundleID]?.count ?? 0
                counts[c.target.bundleID] = (c.target.appName ?? c.target.bundleID, cur + 1)
            case .menuSelect(let m):
                let cur = counts[m.bundleID]?.count ?? 0
                counts[m.bundleID] = (m.appName ?? m.bundleID, cur + 1)
            default:
                break
            }
        }
        guard let best = counts.max(by: { $0.value.count < $1.value.count }) else { return nil }
        return (best.key, best.value.name)
    }

    private func silentBadgeText(verdict: SilentModeVerdict, mode: ExecutionConfig.Mode) -> String {
        if mode == .silent { return "On (background)" }
        switch verdict.state {
        case .working: return "Tested & working"
        case .failed: return "Needs foreground"
        case .ineligible: return "Foreground only"
        case .untested: return "Needs test"
        }
    }

    private func silentBadgeColor(verdict: SilentModeVerdict, mode: ExecutionConfig.Mode) -> Color {
        if mode == .silent || verdict.state == .working { return LyreTheme.liveGreen }
        if verdict.state == .failed { return LyreTheme.vermilion }
        return .secondary
    }

    private func runProbe(_ macro: Binding<LyreMacro>) {
        silentProbeRunning = true
        silentProbeAwaitingVerdict = false
        silentProbeError = nil
        let targetMacro = macro.wrappedValue
        Task { @MainActor in
            let result = await model.runSilentProbe(targetMacro)
            silentProbeRunning = false
            switch result {
            case .success:
                silentProbeAwaitingVerdict = true
            case .failure(let err):
                silentProbeError = err.localizedDescription
                var copy = macro.wrappedValue
                copy.execution.silentVerdict = SilentModeVerdict(
                    state: .failed,
                    reason: err.localizedDescription,
                    verifiedAt: Date()
                )
                copy.execution.mode = .foreground
                macro.wrappedValue = copy
            }
        }
    }

    private func startHotkeyCapture(for macro: Binding<LyreMacro>) {
        stopHotkeyCapture()
        isCapturingHotkey = true
        hotkeyConflicts = []
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopHotkeyCapture()
                return nil
            }
            var mods: [KeyModifier] = []
            if event.modifierFlags.contains(.control) { mods.append(.control) }
            if event.modifierFlags.contains(.option) { mods.append(.option) }
            if event.modifierFlags.contains(.shift) { mods.append(.shift) }
            if event.modifierFlags.contains(.command) { mods.append(.command) }
            guard !mods.isEmpty else { return nil }
            let binding = HotkeyBinding(keyCode: event.keyCode, modifiers: mods)
            var copy = macro.wrappedValue
            copy.trigger.hotkey = binding
            macro.wrappedValue = copy
            hotkeyConflicts = model.macroHotkeyConflicts(for: binding, excluding: copy.id, targetBundleID: copy.scope.lockedBundleID)
            stopHotkeyCapture()
            return nil
        }
    }

    private func stopHotkeyCapture() {
        isCapturingHotkey = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
