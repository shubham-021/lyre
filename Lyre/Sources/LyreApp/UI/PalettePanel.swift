import AppKit
import LyreCore
import SwiftUI

private final class KeyablePalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PalettePanelController: ObservableObject {
    private let model: LyreAppModel
    private var panel: KeyablePalettePanel?
    private var previousApp: NSRunningApplication?
    private var localKeyMonitor: Any?

    @Published var activeAppBundleID: String?
    @Published var activeAppName: String?
    @Published var searchText = ""
    @Published var selectedIndex = 0
    @Published var pendingDeleteMacroID: UUID?
    @Published var focusRevision = 0
    @Published var scrollRevision = 0

    init(model: LyreAppModel) {
        self.model = model
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    var filteredMacros: [LyreMacro] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visible = model.macros.filter { $0.trigger.showInPalette }
        let ranked = visible.sorted { lhs, rhs in
            let lMatch = lhs.scope.lockedBundleID != nil && lhs.scope.lockedBundleID == activeAppBundleID
            let rMatch = rhs.scope.lockedBundleID != nil && rhs.scope.lockedBundleID == activeAppBundleID
            if lMatch != rMatch { return lMatch }
            return lhs.updatedAt > rhs.updatedAt
        }
        guard !query.isEmpty else { return ranked }
        return ranked.filter { macro in
            if macro.name.lowercased().contains(query) { return true }
            if let app = macro.scope.lockedAppName?.lowercased(), app.contains(query) { return true }
            return macro.steps.contains { $0.userFriendlyLabel.lowercased().contains(query) }
        }
    }

    func toggle() {
        if isVisible {
            hide(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        let fm = NSWorkspace.shared.frontmostApplication
        if fm?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = fm
            activeAppBundleID = fm?.bundleIdentifier
            activeAppName = fm?.localizedName
        }
        searchText = ""
        selectedIndex = 0
        pendingDeleteMacroID = nil
        scrollRevision &+= 1

        let inset = MaskedPanelFactory.shadowInset
        let cardWidth: CGFloat = 520
        let cardHeight: CGFloat = 392

        if panel == nil {
            let content = MaskedPanelFactory.makeContainer(
                rootView: PaletteView(model: model, controller: self),
                material: .popover,
                cornerRadius: 20
            )
            let panel = KeyablePalettePanel(
                contentRect: NSRect(x: 0, y: 0, width: cardWidth + inset * 2, height: cardHeight + inset * 2),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.autorecalculatesKeyViewLoop = false
            panel.contentView = content
            self.panel = panel
        }

        if let panel, let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.midX - (cardWidth + inset * 2) * 0.5
            let y = visible.maxY - cardHeight - visible.height * 0.16 - inset
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            panel.makeFirstResponder(nil)
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            focusRevision &+= 1
        }

        installKeyMonitor()
    }

    func hide(restoreFocus: Bool = false) {
        pendingDeleteMacroID = nil
        removeKeyMonitor()
        panel?.orderOut(nil)
        if restoreFocus {
            previousApp?.activate()
        } else {
            NSApp.deactivate()
        }
    }

    func runSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        run(macro: list[idx])
    }

    func run(macro: LyreMacro) {
        let targetApp = previousApp
        hide(restoreFocus: false)
        if macro.hasPromptBeforeRun {
            model.play(macro, targetPreviousApp: targetApp)
            return
        }
        targetApp?.activate()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            self?.model.play(macro, targetPreviousApp: targetApp)
        }
    }

    func editSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        let macroID = list[idx].id
        hide(restoreFocus: false)
        model.openStepEditor(macroID: macroID)
    }

    func triggerDeleteSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        triggerDelete(macroID: list[idx].id)
    }

    func triggerDelete(macroID: UUID) {
        let list = filteredMacros
        guard let idx = list.firstIndex(where: { $0.id == macroID }) else { return }
        selectedIndex = idx
        if pendingDeleteMacroID == macroID {
            pendingDeleteMacroID = nil
            model.deleteMacro(id: macroID)
            let remaining = filteredMacros.count
            selectedIndex = remaining == 0 ? 0 : min(idx, remaining - 1)
        } else {
            pendingDeleteMacroID = macroID
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 14 && mods == .command {
                self.editSelected()
                return nil
            }
            if (event.keyCode == 51 || event.keyCode == 117) && mods == .command && !self.filteredMacros.isEmpty {
                self.triggerDeleteSelected()
                return nil
            }
            switch event.keyCode {
            case 53:
                if self.pendingDeleteMacroID != nil {
                    self.pendingDeleteMacroID = nil
                    return nil
                }
                self.hide(restoreFocus: true)
                return nil
            case 125:
                let count = self.filteredMacros.count
                if count > 0 {
                    let next = min(self.selectedIndex + 1, count - 1)
                    if next != self.selectedIndex {
                        self.selectedIndex = next
                        self.pendingDeleteMacroID = nil
                    }
                    self.scrollRevision &+= 1
                }
                return nil
            case 126:
                let count = self.filteredMacros.count
                if count > 0 {
                    let prev = max(self.selectedIndex - 1, 0)
                    if prev != self.selectedIndex {
                        self.selectedIndex = prev
                        self.pendingDeleteMacroID = nil
                    }
                    self.scrollRevision &+= 1
                }
                return nil
            case 36, 76:
                self.runSelected()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

private struct PaletteView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject var controller: PalettePanelController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = controller.filteredMacros
        let selectedMacro: LyreMacro? = items.isEmpty
            ? nil
            : items[min(max(controller.selectedIndex, 0), items.count - 1)]

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LyreMascotView(state: model.mascotState, size: 20)

                TextField("Search moves…", text: $controller.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15.5, weight: .regular))
                    .focusEffectDisabled(true)
                    .focused($searchFocused)
                    .onChange(of: controller.searchText) { _, _ in
                        controller.selectedIndex = 0
                        controller.pendingDeleteMacroID = nil
                        controller.scrollRevision &+= 1
                    }

                if let appName = controller.activeAppName {
                    HStack(spacing: 5) {
                        AppIconView(bundleID: controller.activeAppBundleID, size: 14)
                        Text(appName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(LyreTheme.surfaceElevated(for: colorScheme))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Rectangle()
                .fill(LyreTheme.hairline(for: colorScheme))
                .frame(height: 1)

            if items.isEmpty {
                VStack(spacing: 10) {
                    Text(model.macros.isEmpty ? "No moves learned yet." : "No matching moves.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    if model.macros.isEmpty {
                        Button("Record Move") {
                            controller.hide(restoreFocus: true)
                            model.startRecording()
                        }
                        .buttonStyle(LyreActionButtonStyle(tone: .primary(), size: .small))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 3) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, macro in
                                paletteRow(macro: macro, index: idx, isSelected: idx == controller.selectedIndex)
                                    .id(macro.id)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: controller.scrollRevision) { _, _ in
                        guard !items.isEmpty else { return }
                        let clamped = min(max(controller.selectedIndex, 0), items.count - 1)
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(items[clamped].id)
                        }
                    }
                }
            }

            if let selectedMacro, !selectedMacro.steps.isEmpty {
                Rectangle()
                    .fill(LyreTheme.hairline(for: colorScheme))
                    .frame(height: 1)

                stepPreviewStrip(for: selectedMacro)
            }

            Rectangle()
                .fill(LyreTheme.hairline(for: colorScheme))
                .frame(height: 1)

            let selectedConfirmingDelete = selectedMacro.map { controller.pendingDeleteMacroID == $0.id } ?? false
            HStack(spacing: 8) {
                HStack(spacing: 4) { LyreKeycap("↵"); Text("Run") }
                    .fixedSize()
                HStack(spacing: 4) { LyreKeycap("⌘E"); Text("Edit") }
                    .fixedSize()

                Button {
                    controller.triggerDeleteSelected()
                } label: {
                    HStack(spacing: 4) {
                        LyreKeycap("⌘⌫")
                        Text(selectedConfirmingDelete ? "Confirm" : "Delete")
                            .foregroundStyle(selectedConfirmingDelete ? LyreTheme.vermilion : .secondary)
                            .fontWeight(selectedConfirmingDelete ? .semibold : .regular)
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .disabled(selectedMacro == nil)
                .noFocusRing()
                .help(selectedConfirmingDelete ? "Press again to delete selected move" : "Delete selected move (press again to confirm)")

                HStack(spacing: 4) { LyreKeycap("↑↓"); Text("Move") }
                    .fixedSize()
                HStack(spacing: 4) { LyreKeycap("Esc"); Text(controller.pendingDeleteMacroID != nil ? "Cancel" : "Close") }
                    .fixedSize()
                Spacer(minLength: 4)
                Button {
                    controller.hide(restoreFocus: false)
                    model.openStudio()
                } label: {
                    Text("Studio")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .noFocusRing()

                Button {
                    controller.hide(restoreFocus: true)
                    model.startRecording()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "record.circle")
                            .font(.system(size: 10.5))
                        Text("Record")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(LyreTheme.accent)
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .noFocusRing()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 520, height: 392)
        .lyreFloatingShell(cornerRadius: 20)
        .focusEffectDisabled(true)
        .animation(.easeOut(duration: 0.14), value: controller.pendingDeleteMacroID)
        .onAppear {
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: controller.focusRevision) { _, _ in
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private func paletteRow(macro: LyreMacro, index: Int, isSelected: Bool) -> some View {
        let identity = AppIconProvider.appIdentity(for: macro)
        let isAppMatch = macro.scope.lockedBundleID != nil && macro.scope.lockedBundleID == controller.activeAppBundleID
        let isConfirmingDelete = controller.pendingDeleteMacroID == macro.id

        return HStack(spacing: 8) {
            Button {
                controller.run(macro: macro)
            } label: {
                HStack(spacing: 11) {
                    ZStack(alignment: .bottomTrailing) {
                        AppIconView(
                            bundleID: identity.bundleID,
                            size: 24,
                            isSystemFlow: !identity.isLocked && identity.bundleID == nil
                        )
                        if isAppMatch {
                            Circle()
                                .fill(LyreTheme.liveGreen)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.75))
                                .offset(x: 2, y: 2)
                        } else if macro.health.failureCount > 0 {
                            Circle()
                                .fill(LyreTheme.vermilion)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.75))
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(macro.name)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if isAppMatch {
                                Text("Active")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(LyreTheme.liveGreen)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule()
                                            .fill(LyreTheme.liveGreen.opacity(colorScheme == .dark ? 0.16 : 0.11))
                                    )
                            }
                        }

                        Text(subtitle(for: macro, isAppMatch: isAppMatch))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if macro.hasPromptBeforeRun {
                        Image(systemName: "text.cursor")
                            .font(.system(size: 10.5))
                            .foregroundStyle(LyreTheme.accent)
                            .help("Asks for text before running")
                    }

                    if let hk = macro.trigger.hotkey {
                        LyreKeycap(HotkeyDisplay.string(for: hk))
                    }

                    if macro.execution.timingMode == .recorded {
                        Text("Exact")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(LyreTheme.accent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(LyreTheme.accent.opacity(colorScheme == .dark ? 0.14 : 0.10))
                            )
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .noFocusRing()

            Button {
                controller.triggerDelete(macroID: macro.id)
            } label: {
                if isConfirmingDelete {
                    HStack(spacing: 4) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Delete?")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(LyreTheme.vermilion))
                } else {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? .secondary : .tertiary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? LyreTheme.surfaceElevated(for: colorScheme) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .noFocusRing()
            .help(isConfirmingDelete ? "Press again to delete" : "Delete move (press again to confirm)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? LyreTheme.surfaceSelected(for: colorScheme) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isConfirmingDelete
                        ? LyreTheme.vermilion.opacity(0.45)
                        : (isSelected ? LyreTheme.hairlineStrong(for: colorScheme) : Color.clear),
                    lineWidth: 0.75
                )
        )
        .onHover { hovering in
            if hovering { controller.selectedIndex = index }
        }
    }

    private func stepPreviewStrip(for macro: LyreMacro) -> some View {
        let previewSteps = Array(macro.steps.prefix(3))
        let overflow = max(0, macro.steps.count - previewSteps.count)

        return HStack(spacing: 6) {
            ForEach(Array(previewSteps.enumerated()), id: \.element.id) { idx, step in
                if idx > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(step.userFriendlyLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(LyreTheme.surfacePrimary(for: colorScheme))
                    )
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func subtitle(for macro: LyreMacro, isAppMatch: Bool) -> String {
        let countText = "\(macro.steps.count) step\(macro.steps.count == 1 ? "" : "s")"
        if let app = macro.scope.lockedAppName {
            return isAppMatch ? "\(app) · \(countText)" : "\(app) · \(countText)"
        }
        return countText
    }
}
