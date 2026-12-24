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
    @Published var renamingMacroID: UUID?
    @Published var renameDraft = ""
    @Published var focusRevision = 0
    @Published var renameFocusRevision = 0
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
        renamingMacroID = nil
        renameDraft = ""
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
        renamingMacroID = nil
        renameDraft = ""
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

    func beginRenameSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        beginRename(macroID: list[idx].id)
    }

    func beginRename(macroID: UUID) {
        let list = filteredMacros
        guard let idx = list.firstIndex(where: { $0.id == macroID }) else { return }
        pendingDeleteMacroID = nil
        selectedIndex = idx
        renameDraft = list[idx].name
        renamingMacroID = macroID
        scrollRevision &+= 1
        renameFocusRevision &+= 1
    }

    func commitRename() {
        guard let macroID = renamingMacroID else { return }
        let draft = renameDraft
        renamingMacroID = nil
        renameDraft = ""
        model.renameMacro(id: macroID, to: draft)
        let list = filteredMacros
        if let newIdx = list.firstIndex(where: { $0.id == macroID }) {
            selectedIndex = newIdx
        } else if !list.isEmpty {
            selectedIndex = min(max(selectedIndex, 0), list.count - 1)
        } else {
            selectedIndex = 0
        }
        scrollRevision &+= 1
        focusRevision &+= 1
    }

    func cancelRename() {
        guard renamingMacroID != nil else { return }
        renamingMacroID = nil
        renameDraft = ""
        focusRevision &+= 1
    }

    func triggerDeleteSelected() {
        let list = filteredMacros
        guard !list.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), list.count - 1)
        triggerDelete(macroID: list[idx].id)
    }

    func triggerDelete(macroID: UUID) {
        if renamingMacroID != nil {
            cancelRename()
        }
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

            if self.renamingMacroID != nil {
                // Allow active IME composition to commit marked text before handling Return/Esc.
                if let inputClient = self.panel?.firstResponder as? NSTextInputClient,
                   inputClient.hasMarkedText() {
                    return event
                }
                if event.keyCode == 15 && mods == .command {
                    return nil
                }
                switch event.keyCode {
                case 53:
                    self.cancelRename()
                    return nil
                case 36, 76:
                    self.commitRename()
                    return nil
                default:
                    return event
                }
            }

            if event.keyCode == 15 && mods == .command {
                self.beginRenameSelected()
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
    private enum FocusTarget: Hashable {
        case search
        case rename(UUID)
    }

    @ObservedObject var model: LyreAppModel
    @ObservedObject var controller: PalettePanelController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focusedField: FocusTarget?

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
                    .focused($focusedField, equals: .search)
                    .onChange(of: controller.searchText) { _, _ in
                        controller.renamingMacroID = nil
                        controller.renameDraft = ""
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

            if controller.renamingMacroID != nil {
                HStack(spacing: 10) {
                    Button {
                        controller.commitRename()
                    } label: {
                        HStack(spacing: 4) {
                            LyreKeycap("↵")
                            Text("Save")
                                .foregroundStyle(LyreTheme.accent)
                                .fontWeight(.medium)
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                    .pointingHandCursor()

                    Button {
                        controller.cancelRename()
                    } label: {
                        HStack(spacing: 4) {
                            LyreKeycap("Esc")
                            Text("Cancel")
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                    .pointingHandCursor()

                    Spacer(minLength: 4)

                    Text("Renaming move…")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            } else {
                let selectedConfirmingDelete = selectedMacro.map { controller.pendingDeleteMacroID == $0.id } ?? false
                HStack(spacing: 8) {
                    HStack(spacing: 4) { LyreKeycap("↵"); Text("Run") }
                        .fixedSize()

                    Button {
                        controller.beginRenameSelected()
                    } label: {
                        HStack(spacing: 4) {
                            LyreKeycap("⌘R")
                            Text("Rename")
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedMacro == nil)
                    .noFocusRing()
                    .pointingHandCursor(enabled: selectedMacro != nil)
                    .help("Rename selected move (⌘R)")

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
                    .pointingHandCursor(enabled: selectedMacro != nil)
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
                    .pointingHandCursor()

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
                    .pointingHandCursor()
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
        .frame(width: 520, height: 392)
        .lyreFloatingShell(cornerRadius: 20)
        .focusEffectDisabled(true)
        .animation(.easeOut(duration: 0.14), value: controller.pendingDeleteMacroID)
        .onAppear {
            DispatchQueue.main.async { focusedField = .search }
        }
        .onChange(of: controller.focusRevision) { _, _ in
            DispatchQueue.main.async { focusedField = .search }
        }
        .onChange(of: controller.renameFocusRevision) { _, _ in
            guard let macroID = controller.renamingMacroID else { return }
            let initialDraft = controller.renameDraft
            DispatchQueue.main.async {
                guard controller.renamingMacroID == macroID else { return }
                focusedField = .rename(macroID)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                    guard controller.renamingMacroID == macroID,
                          focusedField == .rename(macroID),
                          controller.renameDraft == initialDraft
                    else { return }
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            }
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if case .rename = oldValue, newValue == .search, controller.renamingMacroID != nil {
                controller.cancelRename()
            }
        }
    }

    private func paletteRowIcon(
        identity: (bundleID: String?, name: String, isLocked: Bool),
        macro: LyreMacro,
        isAppMatch: Bool
    ) -> some View {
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
    }

    private func paletteRow(macro: LyreMacro, index: Int, isSelected: Bool) -> some View {
        let identity = AppIconProvider.appIdentity(for: macro)
        let isAppMatch = macro.scope.lockedBundleID != nil && macro.scope.lockedBundleID == controller.activeAppBundleID
        let isConfirmingDelete = controller.pendingDeleteMacroID == macro.id
        let isRenaming = controller.renamingMacroID == macro.id
        let isRenameValid = !controller.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            if isRenaming {
                HStack(spacing: 11) {
                    paletteRowIcon(identity: identity, macro: macro, isAppMatch: isAppMatch)

                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Move name…", text: $controller.renameDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .focusEffectDisabled(true)
                            .focused($focusedField, equals: .rename(macro.id))
                            .onSubmit {
                                controller.commitRename()
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LyreTheme.inputFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(LyreTheme.accent.opacity(0.65), lineWidth: 0.75)
                            )

                        Text(subtitle(for: macro, isAppMatch: isAppMatch))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Button {
                    controller.run(macro: macro)
                } label: {
                    HStack(spacing: 11) {
                        paletteRowIcon(identity: identity, macro: macro, isAppMatch: isAppMatch)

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
                .pointingHandCursor()
            }

            if isRenaming {
                HStack(spacing: 4) {
                    rowControlButton(
                        symbol: "checkmark",
                        size: 10.5,
                        color: isRenameValid ? LyreTheme.accent : Color.secondary.opacity(0.4),
                        enabled: isRenameValid,
                        helpText: "Save name (↵)"
                    ) {
                        controller.commitRename()
                    }

                    rowControlButton(
                        symbol: "xmark",
                        size: 10,
                        color: Color.secondary,
                        enabled: true,
                        helpText: "Cancel rename (Esc)"
                    ) {
                        controller.cancelRename()
                    }
                }
            } else {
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
                .pointingHandCursor()
                .help(isConfirmingDelete ? "Press again to delete" : "Delete move (press again to confirm)")
            }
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
            if hovering, controller.renamingMacroID == nil {
                controller.selectedIndex = index
            }
        }
    }

    private func rowControlButton(
        symbol: String,
        size: CGFloat,
        color: Color,
        enabled: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LyreTheme.surfaceElevated(for: colorScheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .noFocusRing()
        .pointingHandCursor(enabled: enabled)
        .help(helpText)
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
