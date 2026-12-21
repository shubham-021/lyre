import AppKit
import LyreCore
import SwiftUI

struct LyrePopoverView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject private var prefs: AppPreferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmClearAll = false
    @State private var hoveredMacroID: UUID?
    @State private var editingMacroID: UUID?
    @State private var editingName = ""
    @FocusState private var nameFieldFocused: Bool

    init(model: LyreAppModel) {
        self.model = model
        self._prefs = ObservedObject(wrappedValue: model.preferences)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LyreMascotView(state: model.mascotState, size: 22)
                Text("Lyre")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.statusLabel)
                    .font(.caption)
                    .foregroundStyle(statusTextColor)
                Spacer()
                Button {
                    dismiss()
                    model.openPalette()
                } label: {
                    if let hk = prefs.paletteHotkey {
                        LyreKeycap(HotkeyDisplay.string(for: hk))
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Open Palette")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if !model.axTrusted {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Allow Accessibility once so Lyre can watch and replay moves.")
                            .font(.caption)
                            .foregroundStyle(LyreTheme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Setup") {
                            dismiss()
                            model.showOnboarding()
                        }
                        .controlSize(.small)
                    }
                } else if model.needsRelaunchForInput {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Relaunch once so keyboard stop shortcuts wake up.")
                            .font(.caption)
                            .foregroundStyle(LyreTheme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Relaunch Lyre") {
                            model.relaunchApp()
                        }
                        .controlSize(.small)
                    }
                }

                if model.isRecording {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.secureInputPaused ? "Password paused" : "\(model.liveStepCount) step\(model.liveStepCount == 1 ? "" : "s")")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(model.secureInputPaused ? LyreTheme.amber : .primary)
                            if !model.liveAppChain.isEmpty {
                                Text(model.liveAppChain.joined(separator: " → "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button("Stop") {
                            model.stopRecording()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LyreTheme.vermilion)
                        .controlSize(.small)
                    }
                } else {
                    Button {
                        dismiss()
                        model.startRecording()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.axTrusted && !model.needsRelaunchForInput ? LyreTheme.vermilion : Color.gray.opacity(0.5))
                                .frame(width: 7, height: 7)
                            Text("Record Move")
                                .font(.callout.weight(.medium))
                            Spacer()
                            LyreKeycap("⌃⌥⌘.")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LyreTheme.rowHoverFill(for: colorScheme))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.axTrusted || model.needsRelaunchForInput)

                    if !prefs.hideHoverWarning {
                        HStack(alignment: .top, spacing: 6) {
                            Text("Skip hover-only items (like auto-hidden sidebars) — resizing can break them.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button {
                                prefs.hideHoverWarning = true
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let lock = model.lockSuggestion {
                    HStack(spacing: 6) {
                        Text("All steps were in \(lock.appName).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Lock to \(lock.appName)") {
                            model.lockLastMacro(to: lock)
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LyreTheme.accent)
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if !model.macros.isEmpty {
                Divider()

                HStack {
                    Text("Moves (\(model.macros.count))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if confirmClearAll {
                        Button("Cancel") { confirmClearAll = false }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        Button("Confirm") {
                            confirmClearAll = false
                            model.clearAllMacros()
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LyreTheme.vermilion)
                        .buttonStyle(.plain)
                    } else {
                        Button("Clear All") { confirmClearAll = true }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(model.macros) { macro in
                            macroRow(macro)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
                .scrollIndicators(.hidden)
                // Explicit height so MenuBarExtra(.window) never collapses ScrollView down to 1 row.
                .frame(height: CGFloat(min(model.macros.count, 5)) * 30 + 6)
            }

            if let msg = model.lastMessage {
                Divider()
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(model.lastIsSnag ? LyreTheme.vermilion : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }

            Divider()

            HStack {
                Button("Setup & Sounds…") {
                    dismiss()
                    model.showOnboarding()
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Quit") { NSApp.terminate(nil) }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 296)
        .onAppear {
            model.refreshPermissionsOnly()
        }
    }

    @ViewBuilder
    private func macroRow(_ macro: LyreMacro) -> some View {
        let isHovered = hoveredMacroID == macro.id
        let isEditing = editingMacroID == macro.id

        if isEditing {
            HStack(spacing: 6) {
                TextField("Move name", text: $editingName)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .focused($nameFieldFocused)
                    .onSubmit {
                        commitRename(id: macro.id)
                    }
                    .onKeyPress(.escape) {
                        editingMacroID = nil
                        return .handled
                    }
                Button {
                    commitRename(id: macro.id)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LyreTheme.accent)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                Button {
                    editingMacroID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 29)
            .padding(.horizontal, 8)
            .background(LyreTheme.rowHoverFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            HStack(spacing: 4) {
                Button {
                    dismiss()
                    model.play(macro)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: macro.scope.lockedBundleID != nil ? "scope" : "play.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(isHovered ? LyreTheme.accent : .secondary)
                            .frame(width: 12)
                        Text(macro.name)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text("\(macro.steps.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    editingName = macro.name
                    editingMacroID = macro.id
                    DispatchQueue.main.async {
                        nameFieldFocused = true
                    }
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0.45)
                .help("Rename \(macro.name)")

                Button {
                    model.toggleTimingMode(id: macro.id)
                } label: {
                    Image(systemName: macro.execution.timingMode == .recorded ? "clock.fill" : "bolt.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(macro.execution.timingMode == .recorded ? LyreTheme.accent : .secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help(macro.execution.timingMode == .recorded ? "Exact recorded timing (click for Smart Speed)" : "Smart Speed (click for exact recorded timing)")

                Button {
                    model.deleteMacro(id: macro.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0.45)
                .help("Delete \(macro.name)")
            }
            .frame(height: 29)
            .padding(.horizontal, 8)
            .background(
                isHovered ? LyreTheme.rowHoverFill(for: colorScheme) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .onHover { hovering in
                hoveredMacroID = hovering ? macro.id : (hoveredMacroID == macro.id ? nil : hoveredMacroID)
            }
        }
    }

    private func commitRename(id: UUID) {
        model.renameMacro(id: id, to: editingName)
        editingMacroID = nil
    }

    private var statusTextColor: Color {
        if model.lastIsSnag { return LyreTheme.vermilion }
        if !model.axTrusted || model.needsRelaunchForInput || model.secureInputPaused { return LyreTheme.amber }
        if model.isRecording || model.isReplaying { return LyreTheme.accent }
        return .secondary
    }
}
