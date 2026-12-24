import AppKit
import Combine
import LyreCore
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private let model: LyreAppModel
    private var window: NSWindow?

    init(model: LyreAppModel) {
        self.model = model
    }

    func show() {
        model.refreshPermissionsOnly()
        if let window {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = OnboardingView(model: model) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingView(rootView: view)
        // Standard titled macOS window avoids traffic-light overlap and nested border artifacts.
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 510),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Lyre Setup"
        win.isReleasedWhenClosed = false
        win.contentView = hosting
        win.center()
        self.window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        model.preferences.hasCompletedOnboarding = true
        window?.orderOut(nil)
        NSApp.deactivate()
    }
}

struct OnboardingView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject private var prefs: AppPreferences
    @State private var isCapturingCustom = false
    @State private var customConflicts: [HotkeyConflict] = []
    @State private var keyMonitor: Any?

    let onDone: () -> Void
    private let pollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    init(model: LyreAppModel, onDone: @escaping () -> Void) {
        self.model = model
        self._prefs = ObservedObject(wrappedValue: model.preferences)
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LyreMascotView(state: mascotState, size: 28)
                Text("Lyre Setup")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(model.statusLabel)
                    .font(.caption)
                    .foregroundStyle(model.needsRelaunchForInput ? LyreTheme.amber : (model.axTrusted ? LyreTheme.liveGreen : .secondary))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    accessibilitySection
                    Divider().padding(.horizontal, 20)
                    paletteSection
                    Divider().padding(.horizontal, 20)
                    soundsSection
                    Divider().padding(.horizontal, 20)
                    Text("Skip hover-only items (like auto-hidden sidebars) when recording — window resizing can break them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                }
            }
            .scrollIndicators(.hidden)

            Divider()

            HStack {
                Text("Local only. Nothing leaves your Mac.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(model.needsRelaunchForInput ? "Relaunch Lyre" : "Done") {
                    if model.needsRelaunchForInput {
                        model.preferences.hasCompletedOnboarding = true
                        model.relaunchApp()
                    } else {
                        onDone()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(model.needsRelaunchForInput ? LyreTheme.amber : LyreTheme.accent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 480, height: 510)
        .background {
            VisualEffectBackdrop(material: .windowBackground, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()
        }
        .onReceive(pollTimer) { _ in
            model.refreshPermissionsOnly()
        }
        .onDisappear {
            stopCustomCapture()
        }
    }

    private var mascotState: MascotState {
        if model.needsRelaunchForInput { return .paused }
        return model.axTrusted ? .idle : .watching
    }

    private var accessibilitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Accessibility")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(model.axTrusted ? "Allowed" : "Required")
                    .font(.caption)
                    .foregroundStyle(model.axTrusted ? LyreTheme.liveGreen : LyreTheme.amber)
            }
            Text("Required to read controls and replay recorded clicks and typing.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.axTrusted {
                Button("Open System Settings…") {
                    model.openAccessibilitySettings()
                }
                .controlSize(.small)
            } else if model.needsRelaunchForInput {
                HStack(spacing: 8) {
                    Text("Relaunch once so keyboard stop shortcuts activate.")
                        .font(.caption)
                        .foregroundStyle(LyreTheme.amber)
                    Spacer()
                    Button("Relaunch Now") {
                        model.preferences.hasCompletedOnboarding = true
                        model.relaunchApp()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Palette Shortcut")
                    .font(.subheadline.weight(.medium))
                Spacer()
                if let hk = prefs.paletteHotkey {
                    LyreKeycap(HotkeyDisplay.string(for: hk))
                } else {
                    Text("Not set")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 6) {
                ForEach(HotkeyDisplay.safePalettePresets, id: \.label) { preset in
                    let selected = prefs.paletteHotkey == preset.binding
                    Button(preset.label) {
                        stopCustomCapture()
                        model.setPaletteHotkey(preset.binding)
                        customConflicts = model.paletteConflicts(for: preset.binding)
                    }
                    .buttonStyle(.bordered)
                    .tint(selected ? LyreTheme.accent : nil)
                    .controlSize(.small)
                }

                Button(isCapturingCustom ? "Press keys…" : "Custom") {
                    if isCapturingCustom {
                        stopCustomCapture()
                    } else {
                        startCustomCapture()
                    }
                }
                .buttonStyle(.bordered)
                .tint(isCapturingCustom ? LyreTheme.amber : nil)
                .controlSize(.small)

                Spacer()

                Button("Skip") {
                    stopCustomCapture()
                    customConflicts = []
                    model.setPaletteHotkey(nil)
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            ForEach(customConflicts.indices, id: \.self) { idx in
                Text(customConflicts[idx].description)
                    .font(.caption2)
                    .foregroundStyle(LyreTheme.amber)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var soundsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $prefs.soundsEnabled) {
                Text("Sound Cues")
                    .font(.subheadline.weight(.medium))
            }
            .toggleStyle(.switch)
            .tint(LyreTheme.accent)

            ForEach(SoundEvent.allCases) { event in
                let choice = prefs.soundChoice(for: event)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(event.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 78, alignment: .leading)

                        Picker("", selection: Binding(
                            get: { choice.source == .system ? choice.systemName : "__custom__" },
                            set: { newVal in
                                if newVal != "__custom__" {
                                    model.setSystemSound(newVal, for: event)
                                }
                            }
                        )) {
                            if choice.source == .customFile {
                                Text(choice.displayName).tag("__custom__")
                            }
                            ForEach(SoundManager.systemSoundNames, id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)

                        Button("Upload…") {
                            model.uploadCustomSound(for: event)
                        }
                        .controlSize(.small)

                        Button {
                            model.previewSound(for: event)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Preview")
                    }
                    if let warning = model.soundWarnings[event] {
                        Text(warning)
                            .font(.caption2)
                            .foregroundStyle(LyreTheme.amber)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func startCustomCapture() {
        stopCustomCapture()
        isCapturingCustom = true
        customConflicts = []
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopCustomCapture()
                return nil
            }
            var mods: [KeyModifier] = []
            if event.modifierFlags.contains(.control) { mods.append(.control) }
            if event.modifierFlags.contains(.option) { mods.append(.option) }
            if event.modifierFlags.contains(.shift) { mods.append(.shift) }
            if event.modifierFlags.contains(.command) { mods.append(.command) }
            guard !mods.isEmpty else { return nil }
            let binding = HotkeyBinding(keyCode: event.keyCode, modifiers: mods)
            model.setPaletteHotkey(binding)
            customConflicts = model.paletteConflicts(for: binding)
            stopCustomCapture()
            return nil
        }
    }

    private func stopCustomCapture() {
        isCapturingCustom = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
