import AppKit
import Combine
import LyreCore
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let model: LyreAppModel
    private var window: NSWindow?

    init(model: LyreAppModel) {
        self.model = model
        super.init()
    }

    func show() {
        model.refreshPermissionsOnly()
        if let window {
            window.center()
            window.makeFirstResponder(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = OnboardingView(model: model) { [weak self] openStudioAfter in
            self?.close(openStudioAfter: openStudioAfter)
        }
        let hosting = LyreHostingView(rootView: view)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 508),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Lyre Setup"
        win.titlebarAppearsTransparent = true
        win.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.105, green: 0.11, blue: 0.12, alpha: 1.0)
                : NSColor(srgbRed: 0.975, green: 0.976, blue: 0.98, alpha: 1.0)
        }
        win.autorecalculatesKeyViewLoop = false
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = hosting
        win.center()
        self.window = win

        win.makeFirstResponder(nil)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close(openStudioAfter: Bool = false) {
        model.preferences.hasCompletedOnboarding = true
        window?.orderOut(nil)
        if openStudioAfter {
            model.openStudio()
        } else {
            NSApp.deactivate()
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.preferences.hasCompletedOnboarding = true
    }
}

struct OnboardingView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.colorScheme) private var colorScheme
    @State private var isCapturingCustom = false
    @State private var customConflicts: [HotkeyConflict] = []
    @State private var keyMonitor: Any?

    let onDone: (Bool) -> Void
    private let pollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    init(model: LyreAppModel, onDone: @escaping (Bool) -> Void) {
        self.model = model
        self._prefs = ObservedObject(wrappedValue: model.preferences)
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                LyreMascotView(state: mascotState, size: 28)

                Text("Record repetitive tasks once, replay with one key.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    accessibilityCard
                    paletteCard
                    soundsCard

                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                        Text("Skip hover-only items (like auto-hidden sidebars) when recording — window resizing can break them.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)

            Rectangle()
                .fill(LyreTheme.hairline(for: colorScheme))
                .frame(height: 1)

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9.5))
                    Text("Local only · Nothing leaves your Mac")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.tertiary)

                Spacer()

                if model.axTrusted && !model.needsRelaunchForInput {
                    Button("Open Studio") {
                        onDone(true)
                    }
                    .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .regular))
                }

                Button(model.needsRelaunchForInput ? "Relaunch Lyre" : "Done") {
                    if model.needsRelaunchForInput {
                        model.preferences.hasCompletedOnboarding = true
                        model.relaunchApp()
                    } else {
                        onDone(false)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(LyreActionButtonStyle(tone: .primary(model.needsRelaunchForInput ? LyreTheme.amber : LyreTheme.accent), size: .regular))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 508)
        .focusEffectDisabled(true)
        .background {
            LyreTheme.canvasBackground(for: colorScheme)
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

    private var accessibilityCard: some View {
        SpatialCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill((model.axTrusted ? LyreTheme.liveGreen : LyreTheme.amber).opacity(colorScheme == .dark ? 0.16 : 0.11))
                        Image(systemName: model.axTrusted ? "checkmark.shield.fill" : "lock.shield")
                            .font(.system(size: 13))
                            .foregroundStyle(model.axTrusted ? LyreTheme.liveGreen : LyreTheme.amber)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Needed to recognize buttons and replay clicks & typing safely.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    LyreStatusPill(
                        label: model.axTrusted ? "Allowed" : "Required",
                        color: model.axTrusted ? LyreTheme.liveGreen : LyreTheme.amber
                    )
                }

                if !model.axTrusted {
                    HStack {
                        Spacer()
                        Button("Open System Settings…") {
                            model.openAccessibilitySettings()
                        }
                        .buttonStyle(LyreActionButtonStyle(tone: .primary(LyreTheme.amber), size: .small))
                    }
                } else if model.needsRelaunchForInput {
                    HStack(spacing: 10) {
                        Text("Relaunch once so keyboard stop shortcuts activate.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(LyreTheme.amber)
                        Spacer()
                        Button("Relaunch Now") {
                            model.preferences.hasCompletedOnboarding = true
                            model.relaunchApp()
                        }
                        .buttonStyle(LyreActionButtonStyle(tone: .primary(LyreTheme.amber), size: .small))
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LyreTheme.amber.opacity(colorScheme == .dark ? 0.12 : 0.08))
                    )
                }
            }
        }
    }

    private var paletteCard: some View {
        SpatialCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Palette Shortcut")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Open your searchable move launcher anywhere.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let hk = prefs.paletteHotkey {
                        LyreKeycap(HotkeyDisplay.string(for: hk), prominent: true)
                    } else {
                        Text("Not set")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(HotkeyDisplay.safePalettePresets, id: \.label) { preset in
                        let selected = prefs.paletteHotkey == preset.binding
                        Button {
                            stopCustomCapture()
                            model.setPaletteHotkey(preset.binding)
                            customConflicts = model.paletteConflicts(for: preset.binding)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(selected ? LyreTheme.accent : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(
                                            selected
                                                ? LyreTheme.accent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                                : LyreTheme.surfaceElevated(for: colorScheme)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            selected
                                                ? LyreTheme.accent.opacity(0.45)
                                                : LyreTheme.hairline(for: colorScheme),
                                            lineWidth: 0.75
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                    }

                    Button {
                        if isCapturingCustom {
                            stopCustomCapture()
                        } else {
                            startCustomCapture()
                        }
                    } label: {
                        Text(isCapturingCustom ? "Press keys…" : "Custom")
                            .font(.system(size: 11, weight: isCapturingCustom ? .semibold : .medium))
                            .foregroundStyle(isCapturingCustom ? LyreTheme.amber : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        isCapturingCustom
                                            ? LyreTheme.amber.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                            : LyreTheme.surfaceElevated(for: colorScheme)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isCapturingCustom
                                            ? LyreTheme.amber.opacity(0.45)
                                            : LyreTheme.hairline(for: colorScheme),
                                        lineWidth: 0.75
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()

                    Spacer()

                    if prefs.paletteHotkey != nil {
                        Button("Skip") {
                            stopCustomCapture()
                            customConflicts = []
                            model.setPaletteHotkey(nil)
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .noFocusRing()
                    }
                }

                ForEach(customConflicts.indices, id: \.self) { idx in
                    Text(customConflicts[idx].description)
                        .font(.system(size: 11))
                        .foregroundStyle(LyreTheme.amber)
                }
            }
        }
    }

    private var soundsCard: some View {
        SpatialCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sound Cues")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Subtle audio feedback when moves start, finish, or snag.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $prefs.soundsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(LyreTheme.accent)
                        .noFocusRing()
                }

                VStack(spacing: 7) {
                    ForEach(SoundEvent.allCases) { event in
                        let choice = prefs.soundChoice(for: event)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(event.title)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 78, alignment: .leading)

                                Menu {
                                    if choice.source == .customFile {
                                        Button {
                                            // Display-only item preserves the active custom sound checkmark in Menu.
                                        } label: {
                                            HStack {
                                                Text(choice.displayName)
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                    ForEach(SoundManager.systemSoundNames, id: \.self) { name in
                                        Button {
                                            model.setSystemSound(name, for: event)
                                        } label: {
                                            HStack {
                                                Text(name)
                                                if choice.source == .system && choice.systemName == name {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(choice.source == .customFile ? choice.displayName : choice.systemName)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(LyreTheme.surfaceElevated(for: colorScheme))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                                    )
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .noFocusRing()

                                Button("Upload…") {
                                    model.uploadCustomSound(for: event)
                                }
                                .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .small))

                                Button {
                                    model.previewSound(for: event)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 22)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(LyreTheme.surfaceElevated(for: colorScheme))
                                        )
                                }
                                .buttonStyle(.plain)
                                .noFocusRing()
                                .help("Preview")
                            }
                            if let warning = model.soundWarnings[event] {
                                Text(warning)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(LyreTheme.amber)
                            }
                        }
                    }
                }
            }
        }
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
