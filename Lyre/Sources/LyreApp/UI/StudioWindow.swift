import AppKit
import LyreCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StudioWindowController: NSObject, NSWindowDelegate {
    private let model: LyreAppModel
    private var window: NSWindow?
    private var retargetBanner: NSPanel?
    private var hostingController: LyreHostingView<StudioRootView>?
    private let state = StudioSelectionState()

    var retargetBannerQuartzFrame: CGRect? {
        guard let panel = retargetBanner, panel.isVisible,
              let primary = NSScreen.screens.first else { return nil }
        let f = panel.frame
        return CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    init(model: LyreAppModel) {
        self.model = model
        super.init()
    }

    func show(selecting macroID: UUID? = nil) {
        if let macroID {
            state.selectedMacroID = macroID
        } else if state.selectedMacroID == nil || !model.macros.contains(where: { $0.id == state.selectedMacroID }) {
            state.selectedMacroID = model.macros.first?.id
        }

        if let existing = window {
            existing.makeFirstResponder(nil)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = StudioRootView(model: model, state: state, controller: self)
        let hosting = LyreHostingView(rootView: rootView)
        hostingController = hosting

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Lyre Studio"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.autorecalculatesKeyViewLoop = false
        win.minSize = NSSize(width: 760, height: 500)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = hosting
        win.center()
        self.window = win

        win.makeFirstResponder(nil)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hideForRecording() {
        window?.orderOut(nil)
    }

    func close() {
        hideRetargetBanner(reopenMacroID: nil)
        window?.orderOut(nil)
        state.stopHotkeyCapture()
    }

    func resignFieldFocus() {
        window?.makeFirstResponder(nil)
    }

    func windowWillClose(_ notification: Notification) {
        state.stopHotkeyCapture()
    }

    func showRetargetBanner(onCancel: @escaping () -> Void) {
        let hosting = LyreHostingView(rootView: RetargetBannerView(onCancel: onCancel))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        if retargetBanner == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 296, height: 56),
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
        if let id = reopenMacroID, model.macros.contains(where: { $0.id == id }) {
            show(selecting: id)
        }
    }
}

@MainActor
final class StudioSelectionState: ObservableObject {
    enum SidebarFilter: String, CaseIterable {
        case all = "All"
        case locked = "App-Locked"
        case flows = "Flows"
    }

    @Published var selectedMacroID: UUID?
    @Published var isSidebarVisible = true
    @Published var searchText = ""
    @Published var filter: SidebarFilter = .all
    @Published var isCapturingHotkey = false
    @Published var hotkeyConflicts: [HotkeyConflict] = []

    private var keyMonitor: Any?

    func startHotkeyCapture(
        onCaptured: @escaping (HotkeyBinding) -> [HotkeyConflict],
        onCancel: @escaping () -> Void = {}
    ) {
        stopHotkeyCapture()
        isCapturingHotkey = true
        hotkeyConflicts = []
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.stopHotkeyCapture()
                onCancel()
                return nil
            }
            var mods: [KeyModifier] = []
            if event.modifierFlags.contains(.control) { mods.append(.control) }
            if event.modifierFlags.contains(.option) { mods.append(.option) }
            if event.modifierFlags.contains(.shift) { mods.append(.shift) }
            if event.modifierFlags.contains(.command) { mods.append(.command) }
            guard !mods.isEmpty else { return nil }
            let binding = HotkeyBinding(keyCode: event.keyCode, modifiers: mods)
            let conflicts = onCaptured(binding)
            self.hotkeyConflicts = conflicts
            self.stopHotkeyCapture()
            return nil
        }
    }

    func stopHotkeyCapture() {
        isCapturingHotkey = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

private struct RetargetBannerView: View {
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background { GlassCapsuleBackground(material: .hudWindow) }
            }
            .buttonStyle(.plain)
            .noFocusRing()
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
        }
        .padding(.horizontal, 8)
        .frame(width: 296, height: 56)
        .focusEffectDisabled(true)
    }
}

private struct StudioRootView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject var state: StudioSelectionState
    let controller: StudioWindowController

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            StudioSidebarView(model: model, state: state, controller: controller)
                .frame(width: 256)
                .frame(width: state.isSidebarVisible ? 256 : 0, alignment: .trailing)
                .opacity(state.isSidebarVisible ? 1 : 0)
                .clipped()
                .allowsHitTesting(state.isSidebarVisible)

            Rectangle()
                .fill(LyreTheme.hairline(for: colorScheme))
                .frame(width: state.isSidebarVisible ? 1 : 0)
                .opacity(state.isSidebarVisible ? 1 : 0)
                .ignoresSafeArea()

            ZStack {
                LyreTheme.canvasBackground(for: colorScheme)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    if !state.isSidebarVisible {
                        HStack(spacing: 10) {
                            LyreMascotView(state: model.mascotState, size: 19)
                            Text("Lyre")
                                .font(.system(size: 14.5, weight: .semibold))

                            Button {
                                withAnimation(.easeInOut(duration: 0.34)) {
                                    state.isSidebarVisible = true
                                }
                            } label: {
                                Image(systemName: "sidebar.left")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(LyreTheme.surfaceElevated(for: colorScheme))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                            .noFocusRing()
                            .help("Show Sidebar")

                            Spacer()
                        }
                        .padding(.horizontal, 26)
                        .padding(.top, 26)
                        .padding(.bottom, 6)
                        .transition(.opacity)
                    }

                    if let selectedID = state.selectedMacroID,
                       model.macros.contains(where: { $0.id == selectedID }) {
                        StudioDetailView(
                            model: model,
                            state: state,
                            macroID: selectedID,
                            controller: controller
                        )
                        .id(selectedID)
                    } else {
                        StudioEmptyCanvasView(model: model, controller: controller)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 500)
        .focusEffectDisabled(true)
        .animation(.easeInOut(duration: 0.34), value: state.isSidebarVisible)
        .onChange(of: model.macros.map(\.id)) { _, ids in
            if let current = state.selectedMacroID, ids.contains(current) {
                return
            }
            state.selectedMacroID = ids.first
        }
    }
}

// MARK: - Sidebar

private struct StudioSidebarView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject var state: StudioSelectionState
    let controller: StudioWindowController

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredMacroID: UUID?
    @State private var confirmClearAll = false

    private var filteredMacros: [LyreMacro] {
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.macros.filter { macro in
            switch state.filter {
            case .all: break
            case .locked:
                if macro.scope.lockedBundleID == nil { return false }
            case .flows:
                if macro.scope.lockedBundleID != nil { return false }
            }
            guard !query.isEmpty else { return true }
            if macro.name.lowercased().contains(query) { return true }
            if let app = macro.scope.lockedAppName?.lowercased(), app.contains(query) { return true }
            return macro.steps.contains { $0.userFriendlyLabel.lowercased().contains(query) }
        }
    }

    private var groupedMacros: [(id: String, name: String, bundleID: String?, macros: [LyreMacro])] {
        var order: [String] = []
        var map: [String: (name: String, bundleID: String?, items: [LyreMacro])] = [:]
        for macro in filteredMacros {
            let identity = AppIconProvider.appIdentity(for: macro)
            let key = identity.bundleID ?? "all-apps"
            if map[key] == nil {
                order.append(key)
                map[key] = (identity.name, identity.bundleID, [])
            }
            map[key]?.items.append(macro)
        }
        return order.compactMap { key in
            map[key].map { (id: key, name: $0.name, bundleID: $0.bundleID, macros: $0.items) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Positioned below window traffic lights since the titlebar is hidden.
            HStack(spacing: 8) {
                LyreMascotView(state: model.mascotState, size: 19)
                Text("Lyre")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()

                HStack(spacing: 6) {
                    Button {
                        model.startRecording(reopenStudioAfter: true)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(LyreTheme.surfaceElevated(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                    .disabled(!model.axTrusted || model.needsRelaunchForInput)
                    .help("Record New Move (⌃⌥⌘.)")

                    Button {
                        withAnimation(.easeInOut(duration: 0.34)) {
                            state.isSidebarVisible = false
                        }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(LyreTheme.surfaceElevated(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                    .help("Close Sidebar")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 26)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                TextField("Search moves…", text: $state.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focusEffectDisabled(true)
                if !state.searchText.isEmpty {
                    Button {
                        state.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LyreTheme.inputFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
            )
            .padding(.horizontal, 12)

            HStack(spacing: 3) {
                ForEach(StudioSelectionState.SidebarFilter.allCases, id: \.self) { tab in
                    let active = state.filter == tab
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            state.filter = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? LyreTheme.surfaceSelected(for: colorScheme) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                }
            }
            .padding(2.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LyreTheme.surfacePrimary(for: colorScheme))
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 6)

            if filteredMacros.isEmpty {
                VStack(spacing: 6) {
                    Text(model.macros.isEmpty ? "No moves recorded yet" : "No matching moves")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if !state.searchText.isEmpty || state.filter != .all {
                        Button("Reset filters") {
                            state.searchText = ""
                            state.filter = .all
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(LyreTheme.accent)
                        .noFocusRing()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(groupedMacros, id: \.id) { group in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    AppIconView(
                                        bundleID: group.bundleID,
                                        size: 13,
                                        isSystemFlow: group.bundleID == nil
                                    )
                                    Text(group.name)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(group.macros.count)")
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 1)

                                ForEach(group.macros) { macro in
                                    sidebarRow(macro)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
            }

            Rectangle()
                .fill(LyreTheme.hairline(for: colorScheme))
                .frame(height: 1)

            if confirmClearAll {
                HStack(spacing: 8) {
                    Text("Delete all moves?")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") {
                        confirmClearAll = false
                        model.clearAllMacros()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LyreTheme.vermilion)
                    .buttonStyle(.plain)
                    .noFocusRing()
                    Button("Cancel") {
                        confirmClearAll = false
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .noFocusRing()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                HStack(spacing: 10) {
                    Button {
                        model.showOnboarding()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 11.5))
                            Text("Setup")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()
                    .help("Accessibility, Palette Shortcut & Sounds")

                    Spacer()

                    Button {
                        model.openPalette()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "command")
                                .font(.system(size: 10))
                            Text("Palette")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .noFocusRing()

                    if !model.macros.isEmpty {
                        Menu {
                            Button("Clear All Moves…", role: .destructive) {
                                confirmClearAll = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .noFocusRing()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background {
            VisualEffectBackdrop(material: .sidebar, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()
        }
    }

    private func sidebarRow(_ macro: LyreMacro) -> some View {
        let isSelected = state.selectedMacroID == macro.id
        let isHovered = hoveredMacroID == macro.id
        let identity = AppIconProvider.appIdentity(for: macro)

        return HStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                AppIconView(
                    bundleID: identity.bundleID,
                    size: 20,
                    isSystemFlow: !identity.isLocked && identity.bundleID == nil
                )
                if macro.health.failureCount > 0 {
                    Circle()
                        .fill(LyreTheme.vermilion)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 0.5))
                        .offset(x: 2, y: 2)
                }
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(macro.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text("\(macro.steps.count) step\(macro.steps.count == 1 ? "" : "s")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    if macro.hasPromptBeforeRun {
                        Image(systemName: "text.cursor")
                            .font(.system(size: 9))
                            .foregroundStyle(LyreTheme.accent)
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered {
                Button {
                    model.play(macro)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(LyreTheme.accent)
                        .frame(width: 22, height: 22)
                        .background(LyreTheme.accent.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .noFocusRing()
                .help("Run move")
            } else if let hk = macro.trigger.hotkey {
                LyreKeycap(HotkeyDisplay.string(for: hk))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isSelected
                        ? LyreTheme.surfaceSelected(for: colorScheme)
                        : (isHovered ? LyreTheme.surfaceHover(for: colorScheme) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? LyreTheme.hairlineStrong(for: colorScheme) : Color.clear,
                    lineWidth: 0.75
                )
        )
        .contentShape(Rectangle())
        .pointingHandCursor()
        .onTapGesture {
            state.selectedMacroID = macro.id
        }
        .onHover { hovering in
            hoveredMacroID = hovering ? macro.id : (hoveredMacroID == macro.id ? nil : hoveredMacroID)
        }
    }
}

// MARK: - Empty Canvas

private struct StudioEmptyCanvasView: View {
    @ObservedObject var model: LyreAppModel
    let controller: StudioWindowController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 16) {
            LyreMascotView(state: model.mascotState, size: 44)

            VStack(spacing: 6) {
                Text(model.macros.isEmpty ? "Record your first move" : "Select a move")
                    .font(.system(size: 18, weight: .semibold))
                Text(model.macros.isEmpty
                     ? "Perform a repetitive click or workflow once, bind a key, and let Lyre replay it."
                     : "Choose a move from the sidebar to inspect its steps, tweak timing, or bind a shortcut.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            if !model.axTrusted {
                Button("Allow Accessibility in Setup…") {
                    model.showOnboarding()
                }
                .buttonStyle(LyreActionButtonStyle(tone: .primary(LyreTheme.amber), size: .regular))
            } else if model.needsRelaunchForInput {
                Button("Relaunch to Enable Stop Shortcuts") {
                    model.relaunchApp()
                }
                .buttonStyle(LyreActionButtonStyle(tone: .primary(LyreTheme.amber), size: .regular))
            } else {
                HStack(spacing: 10) {
                    Button {
                        model.startRecording(reopenStudioAfter: true)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "record.circle")
                            Text("Record Move")
                        }
                    }
                    .buttonStyle(LyreActionButtonStyle(tone: .primary(), size: .regular))

                    if let hk = model.preferences.paletteHotkey {
                        HStack(spacing: 5) {
                            Text("or press")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            LyreKeycap(HotkeyDisplay.string(for: hk))
                        }
                    }
                }
            }

            if !model.preferences.hideHoverWarning {
                Text("Tip: Avoid hover-only menus when recording — window resizing can affect them.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Detail Workspace

private struct StudioDetailView: View {
    @ObservedObject var model: LyreAppModel
    @ObservedObject var state: StudioSelectionState
    let macroID: UUID
    let controller: StudioWindowController

    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: LyreMacro?
    @State private var confirmDelete = false
    @State private var debouncedSaveTask: Task<Void, Never>?
    @State private var draggingStepID: UUID?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        Group {
            if let binding = draftBinding {
                detailContent(binding)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { syncFromModel() }
        .onChange(of: model.retargetRevision) { _, _ in syncFromModel() }
        .onChange(of: macroID) { _, _ in
            flushPendingSave()
            isNameFocused = false
            controller.resignFieldFocus()
            state.stopHotkeyCapture()
            confirmDelete = false
            syncFromModel()
        }
        .onChange(of: model.macros) { _, newList in
            // Refresh health / external mutations when not actively typing.
            if debouncedSaveTask == nil, let latest = newList.first(where: { $0.id == macroID }), latest != draft {
                draft = latest
            }
        }
        .onDisappear {
            flushPendingSave()
            state.stopHotkeyCapture()
        }
    }

    private func flushPendingSave() {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        if let draft { model.saveMacro(draft) }
    }

    private func scheduleDebouncedSave(_ updated: LyreMacro) {
        draft = updated
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            debouncedSaveTask = nil
            model.saveMacro(updated)
        }
    }

    private var draftBinding: Binding<LyreMacro>? {
        guard draft != nil else { return nil }
        return Binding(
            get: { draft ?? LyreMacro(name: "") },
            set: { newValue in
                draft = newValue
                model.saveMacro(newValue)
            }
        )
    }

    private func syncFromModel() {
        if let latest = model.macros.first(where: { $0.id == macroID }) {
            draft = latest
            if let hk = latest.trigger.hotkey {
                state.hotkeyConflicts = model.macroHotkeyConflicts(
                    for: hk,
                    excluding: latest.id,
                    targetBundleID: latest.scope.lockedBundleID
                )
            } else {
                state.hotkeyConflicts = []
            }
        } else {
            draft = nil
        }
    }

    @ViewBuilder
    private func detailContent(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        let identity = AppIconProvider.appIdentity(for: m)
        let dominant = AppIconProvider.dominantApp(in: m.steps)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                AppIconView(
                    bundleID: identity.bundleID,
                    size: 36,
                    isSystemFlow: !identity.isLocked && identity.bundleID == nil
                )

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Move name", text: Binding(
                        get: { macro.wrappedValue.name },
                        set: { val in
                            var copy = macro.wrappedValue
                            copy.name = val
                            scheduleDebouncedSave(copy)
                        }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 19, weight: .semibold))
                    .focusEffectDisabled(true)
                    .focused($isNameFocused)
                    .onSubmit { commitName(macro) }
                    .onChange(of: isNameFocused) { _, focused in
                        if !focused, draft?.id == macroID, let binding = draftBinding {
                            saveTrimmedName(binding)
                        }
                    }

                    HStack(spacing: 8) {
                        if m.health.failureCount > 0 {
                            LyreStatusPill(label: "Failed \(m.health.failureCount)×", color: LyreTheme.vermilion)
                        } else {
                            Text("\(m.steps.count) step\(m.steps.count == 1 ? "" : "s")")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        if identity.isLocked {
                            Text("· Locked to \(identity.name)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if m.hasPromptBeforeRun {
                            Image(systemName: "text.cursor")
                                .font(.system(size: 11))
                                .foregroundStyle(LyreTheme.accent)
                                .help("Asks before running")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Button {
                        flushPendingSave()
                        model.dryRun(m)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "eye")
                                .font(.system(size: 11.5))
                            Text("Dry Run")
                        }
                    }
                    .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .regular))
                    .disabled(!m.hasVisibleClickTargets)
                    .help(m.hasVisibleClickTargets
                          ? "Preview where clicks will land without clicking"
                          : "Available for moves that click open apps")

                    Button {
                        flushPendingSave()
                        controller.close()
                        model.play(m)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10))
                            Text("Play")
                        }
                    }
                    .buttonStyle(LyreActionButtonStyle(tone: .primary(), size: .regular))

                    Menu {
                        Button {
                            model.duplicateMacro(id: m.id, openInEditor: true)
                        } label: {
                            Label("Duplicate Move", systemImage: "plus.square.on.square")
                        }
                        Divider()
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Delete Move…", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(LyreTheme.surfaceElevated(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .noFocusRing()
                }
                .fixedSize()
            }
            .padding(.horizontal, 26)
            .padding(.top, state.isSidebarVisible ? 16 : 6)
            .padding(.bottom, 14)

            if confirmDelete {
                HStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(LyreTheme.vermilion)
                    Text("Delete \"\(m.name)\"? This cannot be undone.")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("Cancel") { confirmDelete = false }
                        .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .small))
                    Button("Confirm Delete") {
                        confirmDelete = false
                        model.deleteMacro(id: m.id)
                    }
                    .buttonStyle(LyreActionButtonStyle(tone: .destructive, size: .small))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LyreTheme.vermilion.opacity(colorScheme == .dark ? 0.14 : 0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LyreTheme.vermilion.opacity(0.32), lineWidth: 0.75)
                )
                .padding(.horizontal, 26)
                .padding(.bottom, 12)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if m.scope.lockedBundleID == nil,
                       let suggestion = EventCoalescer.suggestAppLock(for: m.steps) {
                        HStack(spacing: 10) {
                            AppIconView(bundleID: suggestion.bundleID, size: 18)
                            Text("All \(suggestion.stepCount) steps happen in \(suggestion.appName). Lock to it so moving the window never breaks this move.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Lock to \(suggestion.appName)") {
                                var copy = macro.wrappedValue
                                copy.scope.kind = .appAction
                                copy.scope.lockedBundleID = suggestion.bundleID
                                copy.scope.lockedAppName = suggestion.appName
                                macro.wrappedValue = copy
                            }
                            .buttonStyle(LyreActionButtonStyle(tone: .secondary, size: .small))
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(LyreTheme.accent.opacity(colorScheme == .dark ? 0.09 : 0.07))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(LyreTheme.accent.opacity(0.24), lineWidth: 0.75)
                        )
                    }

                    HStack(alignment: .top, spacing: 12) {
                        triggerAndTimingCard(macro)
                        scopeAndBackgroundCard(macro, dominantApp: dominant)
                    }

                    stepsTimelineSection(macro)
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func saveTrimmedName(_ macro: Binding<LyreMacro>) {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        let trimmed = macro.wrappedValue.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            syncFromModel()
        } else if trimmed != macro.wrappedValue.name || model.macros.first(where: { $0.id == macro.wrappedValue.id })?.name != trimmed {
            var copy = macro.wrappedValue
            copy.name = trimmed
            macro.wrappedValue = copy
        }
    }

    private func commitName(_ macro: Binding<LyreMacro>) {
        saveTrimmedName(macro)
        isNameFocused = false
        DispatchQueue.main.async {
            controller.resignFieldFocus()
        }
    }

    // MARK: - Spatial Cards

    private func triggerAndTimingCard(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        return SpatialCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("TRIGGER & SPEED")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)

                HStack(spacing: 8) {
                    Text("Shortcut")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()

                    if state.isCapturingHotkey {
                        Button {
                            state.stopHotkeyCapture()
                        } label: {
                            LyreKeycap("Press keys…", prominent: true)
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                    } else if let hk = m.trigger.hotkey {
                        HStack(spacing: 5) {
                            Button {
                                beginHotkeyCapture(for: macro)
                            } label: {
                                LyreKeycap(HotkeyDisplay.string(for: hk))
                            }
                            .buttonStyle(.plain)
                            .noFocusRing()
                            .help("Click to change shortcut")

                            Button {
                                state.stopHotkeyCapture()
                                state.hotkeyConflicts = []
                                var copy = macro.wrappedValue
                                copy.trigger.hotkey = nil
                                macro.wrappedValue = copy
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .noFocusRing()
                            .help("Clear shortcut")
                        }
                    } else {
                        Button {
                            beginHotkeyCapture(for: macro)
                        } label: {
                            Text("Bind shortcut")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(LyreTheme.surfaceElevated(for: colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                    }
                }

                ForEach(state.hotkeyConflicts.indices, id: \.self) { idx in
                    Text(state.hotkeyConflicts[idx].description)
                        .font(.system(size: 11))
                        .foregroundStyle(LyreTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Text("Show in Palette")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { macro.wrappedValue.trigger.showInPalette },
                        set: { val in
                            var copy = macro.wrappedValue
                            copy.trigger.showInPalette = val
                            macro.wrappedValue = copy
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(LyreTheme.accent)
                    .noFocusRing()
                }

                HStack {
                    Text("Playback")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 2) {
                        timingChip(
                            title: "Smart",
                            selected: m.execution.timingMode == .smart
                        ) {
                            var copy = macro.wrappedValue
                            copy.execution.timingMode = .smart
                            macro.wrappedValue = copy
                        }
                        timingChip(
                            title: "Exact",
                            selected: m.execution.timingMode == .recorded
                        ) {
                            var copy = macro.wrappedValue
                            copy.execution.timingMode = .recorded
                            macro.wrappedValue = copy
                        }
                    }
                    .padding(2)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LyreTheme.inputFill(for: colorScheme))
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func timingChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(selected ? LyreTheme.surfaceSelected(for: colorScheme) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .noFocusRing()
    }

    private func scopeAndBackgroundCard(
        _ macro: Binding<LyreMacro>,
        dominantApp: (bundleID: String, appName: String)?
    ) -> some View {
        let m = macro.wrappedValue
        let lockAppName = m.scope.lockedAppName ?? dominantApp?.appName
        let lockBundleID = m.scope.lockedBundleID ?? dominantApp?.bundleID

        return SpatialCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("SCOPE & WINDOW")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)

                HStack(spacing: 8) {
                    Text(lockAppName.map { "Lock to \($0)" } ?? "Lock to app")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()

                    if m.scope.kind == .appAction && m.scope.lockedBundleID != nil {
                        Menu {
                            missingAppMenuItem("Launch if closed", policy: .launch, current: m.scope.missingAppPolicy, macro: macro)
                            missingAppMenuItem("Notify only", policy: .notify, current: m.scope.missingAppPolicy, macro: macro)
                            missingAppMenuItem("Stop if closed", policy: .abort, current: m.scope.missingAppPolicy, macro: macro)
                        } label: {
                            LyreDropdownPillLabel(title: missingAppLabel(m.scope.missingAppPolicy))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .noFocusRing()
                    }

                    Toggle("", isOn: Binding(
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
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(LyreTheme.accent)
                    .disabled(lockBundleID == nil && m.scope.lockedBundleID == nil)
                    .noFocusRing()
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Window")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            Button {
                                var copy = macro.wrappedValue
                                copy.scope.windowRule.mode = .frontmost
                                copy.scope.windowRule.value = nil
                                copy.scope.windowRule.strictGuard = false
                                macro.wrappedValue = copy
                            } label: {
                                HStack {
                                    Text("Any window")
                                    if m.scope.windowRule.mode != .titleContains {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            Button {
                                var copy = macro.wrappedValue
                                copy.scope.windowRule.mode = .titleContains
                                macro.wrappedValue = copy
                            } label: {
                                HStack {
                                    Text("Title contains")
                                    if m.scope.windowRule.mode == .titleContains {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        } label: {
                            LyreDropdownPillLabel(
                                title: m.scope.windowRule.mode == .titleContains ? "Title contains" : "Any window"
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .noFocusRing()
                    }

                    if m.scope.windowRule.mode == .titleContains {
                        HStack(spacing: 6) {
                            TextField("e.g. Inbox or #general", text: Binding(
                                get: { macro.wrappedValue.scope.windowRule.value ?? "" },
                                set: { val in
                                    var copy = macro.wrappedValue
                                    copy.scope.windowRule.value = val
                                    scheduleDebouncedSave(copy)
                                }
                            ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .focusEffectDisabled(true)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LyreTheme.inputFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                            )
                            .onSubmit {
                                flushPendingSave()
                                DispatchQueue.main.async { controller.resignFieldFocus() }
                            }

                            Toggle("Strict", isOn: Binding(
                                get: { macro.wrappedValue.scope.windowRule.strictGuard },
                                set: { val in
                                    var copy = macro.wrappedValue
                                    copy.scope.windowRule.strictGuard = val
                                    macro.wrappedValue = copy
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                            .noFocusRing()
                            .help("Stop safely if the window title doesn't match")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Visual Step Timeline

    private func stepsTimelineSection(_ macro: Binding<LyreMacro>) -> some View {
        let m = macro.wrappedValue
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("WORKFLOW")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)
                Text("· \(m.steps.count) step\(m.steps.count == 1 ? "" : "s")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if m.steps.count > 1 {
                    Text("Drag steps to reorder")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 4)

            if m.steps.isEmpty {
                SpatialCard {
                    Text("No steps remaining in this move.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(m.steps.enumerated()), id: \.element.id) { idx, step in
                        TimelineStepRow(
                            macro: macro,
                            index: idx,
                            step: step,
                            isFirst: idx == 0,
                            isLast: idx == m.steps.count - 1,
                            isDragging: draggingStepID == step.id,
                            onRetarget: {
                                model.startRetarget(macroID: m.id, stepID: step.id)
                            },
                            onMoveUp: {
                                moveStep(macro, from: idx, to: idx - 1)
                            },
                            onMoveDown: {
                                moveStep(macro, from: idx, to: idx + 1)
                            },
                            onDelete: {
                                var copy = macro.wrappedValue
                                copy.steps.remove(at: idx)
                                macro.wrappedValue = copy
                            },
                            onDebouncedTextChange: { updatedMacro in
                                scheduleDebouncedSave(updatedMacro)
                            }
                        )
                        .onDrag {
                            draggingStepID = step.id
                            return NSItemProvider(object: step.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: StepReorderDropDelegate(
                                targetStepID: step.id,
                                draggingStepID: $draggingStepID,
                                moveAction: { fromID, toID in
                                    var copy = macro.wrappedValue
                                    guard let fromIdx = copy.steps.firstIndex(where: { $0.id == fromID }),
                                          let toIdx = copy.steps.firstIndex(where: { $0.id == toID }),
                                          fromIdx != toIdx else { return }
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        let item = copy.steps.remove(at: fromIdx)
                                        copy.steps.insert(item, at: toIdx)
                                        macro.wrappedValue = copy
                                    }
                                }
                            )
                        )
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func moveStep(_ macro: Binding<LyreMacro>, from: Int, to: Int) {
        var copy = macro.wrappedValue
        guard from != to, to >= 0, to < copy.steps.count else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            let item = copy.steps.remove(at: from)
            copy.steps.insert(item, at: to)
            macro.wrappedValue = copy
        }
    }

    private func missingAppLabel(_ policy: MacroScope.MissingAppPolicy) -> String {
        switch policy {
        case .launch: return "Launch if closed"
        case .notify: return "Notify only"
        case .abort: return "Stop if closed"
        }
    }

    @ViewBuilder
    private func missingAppMenuItem(
        _ title: String,
        policy: MacroScope.MissingAppPolicy,
        current: MacroScope.MissingAppPolicy,
        macro: Binding<LyreMacro>
    ) -> some View {
        Button {
            var copy = macro.wrappedValue
            copy.scope.missingAppPolicy = policy
            macro.wrappedValue = copy
        } label: {
            HStack {
                Text(title)
                if current == policy {
                    Image(systemName: "checkmark")
                }
            }
        }
    }

    private func beginHotkeyCapture(for macro: Binding<LyreMacro>) {
        state.startHotkeyCapture { binding in
            var copy = macro.wrappedValue
            copy.trigger.hotkey = binding
            macro.wrappedValue = copy
            return model.macroHotkeyConflicts(
                for: binding,
                excluding: copy.id,
                targetBundleID: copy.scope.lockedBundleID
            )
        }
    }
}

// MARK: - Timeline Step Row

private struct TimelineStepRow: View {
    @Binding var macro: LyreMacro
    let index: Int
    let step: MacroStep
    let isFirst: Bool
    let isLast: Bool
    let isDragging: Bool
    let onRetarget: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void
    let onDebouncedTextChange: (LyreMacro) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : LyreTheme.connectorLine(for: colorScheme))
                    .frame(width: 1.5, height: 12)

                ZStack {
                    Circle()
                        .fill(LyreTheme.surfaceElevated(for: colorScheme))
                        .frame(width: 22, height: 22)
                    Circle()
                        .strokeBorder(LyreTheme.hairlineStrong(for: colorScheme), lineWidth: 0.75)
                        .frame(width: 22, height: 22)
                    Text("\(index + 1)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Rectangle()
                    .fill(isLast ? Color.clear : LyreTheme.connectorLine(for: colorScheme))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    stepVisualBadge

                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.userFriendlyLabel)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if let meta = stepMetadata(step) {
                                Text(meta)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            if case .textBlock(let t) = step.kind, t.promptBeforeRun {
                                Image(systemName: "text.cursor")
                                    .font(.system(size: 10))
                                    .foregroundStyle(LyreTheme.accent)
                                    .help("Asks before running")
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if !isFirst {
                        delayField
                    }

                    if canRetarget(step.kind) {
                        Button(action: onRetarget) {
                            HStack(spacing: 4) {
                                Image(systemName: "scope")
                                    .font(.system(size: 10.5))
                                Text("Re-target")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LyreTheme.surfaceElevated(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                        .help("Click the new spot on screen to re-link this step")
                    }

                    HStack(spacing: 2) {
                        Button(action: onMoveUp) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .disabled(isFirst)
                        .foregroundStyle(isFirst ? .tertiary : .secondary)
                        .noFocusRing()
                        .help("Move up")

                        Button(action: onMoveDown) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .disabled(isLast)
                        .foregroundStyle(isLast ? .tertiary : .secondary)
                        .noFocusRing()
                        .help("Move down")

                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundStyle(isHovering ? LyreTheme.vermilion : Color.secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .noFocusRing()
                        .help("Delete step")
                    }
                }

                if case .textBlock(let t) = step.kind {
                    textBlockControls(textStep: t)
                        .padding(.leading, 34)
                } else if case .delay(let d) = step.kind {
                    HStack(spacing: 6) {
                        Text("Pause for")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        TextField("ms", value: Binding(
                            get: { d.milliseconds },
                            set: { val in
                                var copy = macro
                                copy.steps[index].kind = .delay(DelayStep(milliseconds: max(0, min(val, 30_000))))
                                macro = copy
                            }
                        ), format: .number)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5).monospacedDigit())
                        .focusEffectDisabled(true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .frame(width: 68)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LyreTheme.inputFill(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                        )
                        Text("ms")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 34)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovering ? LyreTheme.surfaceElevated(for: colorScheme) : LyreTheme.surfacePrimary(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHovering ? LyreTheme.hairlineStrong(for: colorScheme) : LyreTheme.hairline(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
            .padding(.bottom, isLast ? 0 : 8)
        }
        .opacity(isDragging ? 0.5 : 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
    }

    @ViewBuilder
    private var stepVisualBadge: some View {
        if let info = AppIconProvider.stepBundleInfo(for: step) {
            ZStack(alignment: .bottomTrailing) {
                AppIconView(bundleID: info.bundleID, size: 24)
                Image(systemName: stepIcon(for: step.kind))
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 13, height: 13)
                    .background(
                        Circle()
                            .fill(LyreTheme.canvasBackground(for: colorScheme))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(LyreTheme.hairlineStrong(for: colorScheme), lineWidth: 0.6)
                    )
                    .offset(x: 3, y: 3)
            }
            .frame(width: 24, height: 24)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(stepAccent(for: step.kind).opacity(colorScheme == .dark ? 0.14 : 0.10))
                Image(systemName: stepIcon(for: step.kind))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(stepAccent(for: step.kind))
            }
            .frame(width: 24, height: 24)
        }
    }

    private var delayField: some View {
        HStack(spacing: 3) {
            TextField("0", value: Binding(
                get: { step.recordedDelayMs ?? 0 },
                set: { val in
                    var copy = macro
                    let clamped = max(0, min(val, 15_000))
                    copy.steps[index].recordedDelayMs = clamped > 0 ? clamped : nil
                    macro = copy
                }
            ), format: .number)
            .textFieldStyle(.plain)
            .font(.system(size: 10.5).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 38)
            .focusEffectDisabled(true)
            Text("ms")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LyreTheme.inputFill(for: colorScheme))
        )
        .help("Recorded wait before this step (used in Exact Timing)")
    }

    private func textBlockControls(textStep: TextBlockStep) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Group {
                    if textStep.isSecret {
                        SecureField("Default text", text: Binding(
                            get: { textStep.value },
                            set: { val in
                                var copy = macro
                                guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
                                t.value = val
                                copy.steps[index].kind = .textBlock(t)
                                onDebouncedTextChange(copy)
                            }
                        ))
                    } else {
                        TextField("Default text", text: Binding(
                            get: { textStep.value },
                            set: { val in
                                var copy = macro
                                guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
                                t.value = val
                                copy.steps[index].kind = .textBlock(t)
                                onDebouncedTextChange(copy)
                            }
                        ))
                    }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focusEffectDisabled(true)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LyreTheme.inputFill(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(LyreTheme.hairline(for: colorScheme), lineWidth: 0.75)
                )

                Button {
                    var copy = macro
                    guard index < copy.steps.count, case .textBlock(var t) = copy.steps[index].kind else { return }
                    t.promptBeforeRun.toggle()
                    copy.steps[index].kind = .textBlock(t)
                    macro = copy
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.cursor")
                            .font(.system(size: 10))
                        Text("Ask before running")
                            .font(.system(size: 11, weight: textStep.promptBeforeRun ? .semibold : .medium))
                    }
                    .foregroundStyle(textStep.promptBeforeRun ? LyreTheme.accent : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                textStep.promptBeforeRun
                                    ? LyreTheme.accent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                    : LyreTheme.surfaceElevated(for: colorScheme)
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                textStep.promptBeforeRun
                                    ? LyreTheme.accent.opacity(0.35)
                                    : LyreTheme.hairline(for: colorScheme),
                                lineWidth: 0.75
                            )
                    )
                }
                .buttonStyle(.plain)
                .noFocusRing()
                .help("Show a quick box with this default pre-filled before Step 1 fires")
            }

            if textStep.promptBeforeRun {
                Text("Lyre will ask for this text before Step 1 starts. Your saved default stays unchanged.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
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
        case .delay: return "pause.circle"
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
}

private struct StepReorderDropDelegate: DropDelegate {
    let targetStepID: UUID
    @Binding var draggingStepID: UUID?
    let moveAction: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingStepID, draggingStepID != targetStepID else { return }
        moveAction(draggingStepID, targetStepID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingStepID = nil
        return true
    }
}
