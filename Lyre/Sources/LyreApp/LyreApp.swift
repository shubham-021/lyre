import AppKit
import ApplicationServices
import LyreCore
import SwiftUI

@main
struct LyreApp: App {
    @StateObject private var model = LyreShellModel()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            LyrePopoverView(model: model)
        } label: {
            Image(systemName: model.isRecording ? "record.circle.fill" : "bird")
        }
        .menuBarExtraStyle(.window)
    }
}

private struct LyrePopoverView: View {
    @ObservedObject var model: LyreShellModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClearAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.statusColor)
                    .frame(width: 8, height: 8)
                Text("Lyre")
                    .font(.headline)
                Spacer()
                Text(model.statusLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Group {
                Label("Accessibility: \(model.axTrusted ? "On" : "Off")", systemImage: model.axTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.axTrusted ? .green : .orange)
                Label("Input Monitoring: \(model.listenTrusted ? "On" : "Off")", systemImage: model.listenTrusted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(model.listenTrusted ? .green : .secondary)
            }
            .font(.caption)

            if !model.axTrusted {
                Button("Open Accessibility Settings") {
                    model.openAccessibilitySettings()
                }
            }

            Divider()

            if model.isRecording {
                Text("Captured \(model.liveRawCount) events\(model.secureInputPaused ? " · Password paused" : "")")
                    .font(.caption)
                    .foregroundStyle(model.secureInputPaused ? .orange : .primary)
                Button("Stop Recording") {
                    model.stopRecording()
                }
                .keyboardShortcut(".", modifiers: [.control, .option, .command])
            } else {
                Button("Record Move") {
                    dismiss()
                    model.startRecording()
                }
                .disabled(!model.axTrusted)

                Label("Skip hover-only items (like auto-hidden sidebars) — window resizing can break them.", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let lock = model.lockSuggestion {
                Button("Lock to \(lock.appName) (\(lock.stepCount) steps)") {
                    model.lockLastMacro(to: lock)
                }
            }

            if !model.macros.isEmpty {
                Divider()
                HStack {
                    Text("Saved Moves (\(model.macros.count))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if confirmClearAll {
                        Button("Cancel") {
                            confirmClearAll = false
                        }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                        Button("Confirm Clear") {
                            confirmClearAll = false
                            model.clearAllMacros()
                        }
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .buttonStyle(.borderless)
                    } else {
                        Button("Clear All") {
                            confirmClearAll = true
                        }
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .buttonStyle(.borderless)
                    }
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.macros) { macro in
                            HStack(spacing: 6) {
                                Button {
                                    dismiss()
                                    model.play(macro)
                                } label: {
                                    HStack {
                                        Text(macro.name)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(macro.steps.count)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    model.toggleTimingMode(id: macro.id)
                                } label: {
                                    Image(systemName: macro.execution.timingMode == .recorded ? "clock.fill" : "bolt.fill")
                                        .font(.caption2)
                                        .foregroundStyle(macro.execution.timingMode == .recorded ? .teal : .secondary)
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.borderless)
                                .help(macro.execution.timingMode == .recorded ? "Recorded rhythm (click for Smart Speed)" : "Smart Speed (click for exact recorded timing)")

                                Button {
                                    model.deleteMacro(id: macro.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.borderless)
                                .help("Delete \(macro.name)")
                            }
                            .frame(height: 28)
                            .padding(.horizontal, 4)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                // Explicit height so MenuBarExtra(.window) never collapses ScrollView down to 1 row.
                .frame(height: CGFloat(min(model.macros.count, 5)) * 32)
            }

            if let msg = model.lastMessage {
                Divider()
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Button("Refresh") { model.refreshPermissionsAndMacros() }
                Spacer()
                Button("Quit Lyre") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 280)
    }
}

@MainActor
final class LyreShellModel: ObservableObject {
    @Published var axTrusted = false
    @Published var listenTrusted = false
    @Published var isRecording = false
    @Published var liveRawCount = 0
    @Published var secureInputPaused = false
    @Published var macros: [LyreMacro] = []
    @Published var lastMessage: String?
    @Published var lockSuggestion: AppLockSuggestion?

    private let store = MacroStore()
    private let recorder = RecorderEngine()
    private let playback = PlaybackEngine()
    private let hotkeys = HotkeyManager()
    private var lastSavedMacroID: UUID?

    var statusLabel: String {
        if isRecording { return secureInputPaused ? "Paused (Password)" : "Watching" }
        return axTrusted ? "Ready" : "Needs Access"
    }

    var statusColor: Color {
        if isRecording { return secureInputPaused ? .orange : .teal }
        return axTrusted ? .teal : .orange
    }

    init() {
        recorder.onLiveEvent = { [weak self] _, count, isSecure in
            Task { @MainActor [weak self] in
                self?.liveRawCount = count
                self?.secureInputPaused = isSecure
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
                if case .runMacro(let id) = action, let m = self.macros.first(where: { $0.id == id }) {
                    self.play(m)
                }
            }
        }
        refreshPermissionsAndMacros()
    }

    func refreshPermissionsAndMacros() {
        axTrusted = AXIsProcessTrusted()
        listenTrusted = CGPreflightListenEventAccess()
        Task {
            if let loaded = try? await store.loadAll() {
                macros = loaded
                hotkeys.configure(macros: loaded, paletteHotkey: nil)
            }
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func startRecording() {
        refreshPermissionsAndMacros()
        lockSuggestion = nil
        liveRawCount = 0
        secureInputPaused = false
        hotkeys.setSuspended(true)
        if recorder.start() {
            isRecording = true
                // Never call orderOut on NSApp.windows; it breaks SwiftUI MenuBarExtra popover state.
                NSApp.deactivate()
            lastMessage = "Watching… press ⌃⌥⌘. or double-Esc to stop."
        } else {
            hotkeys.setSuspended(false)
            lastMessage = "Couldn't start watching — check Accessibility (and Input Monitoring if macOS asks)."
        }
    }

    func stopRecording(trimTrailingEscape: Bool = false) {
        guard isRecording else { return }
        let steps = recorder.stopAndBuildSteps(trimTrailingEscape: trimTrailingEscape)
        isRecording = false
        hotkeys.setSuspended(false)

        guard !steps.isEmpty else {
            lastMessage = "Nothing captured."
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
                hotkeys.configure(macros: loaded, paletteHotkey: nil)
                lastMessage = "\(steps.count) move\(steps.count == 1 ? "" : "s") learned."
            } catch {
                lastMessage = error.localizedDescription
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
            lastMessage = "Locked to \(suggestion.appName)."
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
            lastMessage = "\(m.name): \(modeLabel)."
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
                hotkeys.configure(macros: loaded, paletteHotkey: nil)
                lastMessage = "Deleted move."
            } catch {
                lastMessage = error.localizedDescription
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
                hotkeys.configure(macros: [], paletteHotkey: nil)
                lastMessage = "Cleared all moves."
            } catch {
                lastMessage = error.localizedDescription
            }
        }
    }

    func play(_ macro: LyreMacro) {
        hotkeys.setSuspended(true)
        lastMessage = "Replaying \(macro.name)…"
        Task {
            defer { hotkeys.setSuspended(false) }
            do {
                try await playback.run(macro)
                try? await store.recordRunResult(id: macro.id, succeeded: true)
                lastMessage = "Done."
            } catch let err as PlaybackError {
                // Safety pauses aren't broken moves; avoid incrementing failureCount.
                switch err {
                case .overlayAlreadyOpen, .aborted:
                    break
                default:
                    try? await store.recordRunResult(id: macro.id, succeeded: false)
                }
                lastMessage = err.localizedDescription
            } catch {
                try? await store.recordRunResult(id: macro.id, succeeded: false)
                lastMessage = error.localizedDescription
            }
        }
    }
}
