import AppKit
import Combine
import LyreCore

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: LyreAppModel
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var cancellables: Set<AnyCancellable> = []

    init(model: LyreAppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = LyreMenuBarIcon.image(for: model.mascotState)
        }

        // Attach a native NSMenu directly to NSStatusItem (same pattern as standard macOS
        // menu bar apps) so an auto-hidden menu bar stays pinned open until dismissed.
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        model.onDismissPopover = { [weak self] in
            self?.menu.cancelTracking()
        }

        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshIcon()
                }
            }
            .store(in: &cancellables)
    }

    private func refreshIcon() {
        statusItem.button?.image = LyreMenuBarIcon.image(for: model.mascotState)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshPermissionsOnly()
        menu.removeAllItems()

        menu.addItem(.sectionHeader(title: "Lyre · \(model.statusLabel)"))

        if !model.axTrusted {
            let setupItem = makeItem(title: "Allow Accessibility…", symbol: "lock.shield", action: #selector(openSetup))
            menu.addItem(setupItem)
        } else if model.needsRelaunchForInput {
            let relaunchItem = makeItem(title: "Relaunch to Wake Stop Shortcuts", symbol: "arrow.clockwise", action: #selector(relaunchApp))
            menu.addItem(relaunchItem)
        }

        if model.isRecording {
            let info = NSMenuItem(
                title: model.secureInputPaused
                    ? "Password field paused"
                    : "\(model.liveStepCount) step\(model.liveStepCount == 1 ? "" : "s") captured",
                action: nil,
                keyEquivalent: ""
            )
            info.isEnabled = false
            menu.addItem(info)

            menu.addItem(makeItem(
                title: model.isRecordingPaused ? "Resume Recording" : "Pause Recording",
                symbol: model.isRecordingPaused ? "play.fill" : "pause.fill",
                action: #selector(togglePause)
            ))
            let undoItem = makeItem(title: "Undo Last Event", symbol: "arrow.uturn.backward", action: #selector(undoLast))
            undoItem.isEnabled = model.liveRawCount > 0
            menu.addItem(undoItem)
            menu.addItem(makeItem(title: "Stop Recording", symbol: "stop.circle.fill", action: #selector(stopRecording)))
        } else {
            let recordItem = makeItem(title: "Record Move", symbol: "record.circle", action: #selector(startRecording))
            recordItem.isEnabled = model.axTrusted && !model.needsRelaunchForInput
            recordItem.keyEquivalent = "."
            recordItem.keyEquivalentModifierMask = [.control, .option, .command]
            menu.addItem(recordItem)

            if let lock = model.lockSuggestion {
                let lockItem = makeItem(
                    title: "Lock Last Move to \(lock.appName)",
                    symbol: "scope",
                    action: #selector(lockLastMacro)
                )
                menu.addItem(lockItem)
            }
        }

        let paletteItem = makeItem(title: "Open Palette…", symbol: "magnifyingglass", action: #selector(openPalette))
        if let hk = model.preferences.paletteHotkey {
            applyKeyEquivalent(hk, to: paletteItem)
        }
        menu.addItem(paletteItem)

        menu.addItem(.separator())

        if model.macros.isEmpty {
            let empty = NSMenuItem(title: "No moves yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let groups = groupedMacros(model.macros)
            for group in groups {
                menu.addItem(.sectionHeader(title: group.name))
                for macro in group.macros {
                    let symbol: String = {
                        if macro.health.failureCount > 0 { return "exclamationmark.triangle" }
                        if macro.hasPromptBeforeRun { return "text.cursor" }
                        if macro.scope.lockedBundleID != nil { return "scope" }
                        return "play.fill"
                    }()
                    let item = makeItem(title: macro.name, symbol: symbol, action: #selector(playMacro(_:)))
                    item.representedObject = macro.id
                    if let hk = macro.trigger.hotkey {
                        applyKeyEquivalent(hk, to: item)
                    }
                    menu.addItem(item)
                }
            }

            menu.addItem(.separator())

            let manageItem = makeItem(title: "Manage Moves", symbol: "slider.horizontal.3", action: nil)
            let manageMenu = NSMenu()
            manageMenu.autoenablesItems = false
            for macro in model.macros {
                let rowItem = NSMenuItem(title: macro.name, action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.autoenablesItems = false

                let editItem = makeItem(title: "Edit…", symbol: "slider.horizontal.3", action: #selector(editMacro(_:)))
                editItem.representedObject = macro.id
                sub.addItem(editItem)

                let timingTitle = macro.execution.timingMode == .recorded ? "Switch to Smart Speed" : "Switch to Exact Timing"
                let timingItem = makeItem(title: timingTitle, symbol: macro.execution.timingMode == .recorded ? "bolt.fill" : "clock.fill", action: #selector(toggleTiming(_:)))
                timingItem.representedObject = macro.id
                sub.addItem(timingItem)

                let dupItem = makeItem(title: "Duplicate", symbol: "plus.square.on.square", action: #selector(duplicateMacro(_:)))
                dupItem.representedObject = macro.id
                sub.addItem(dupItem)

                sub.addItem(.separator())

                let delItem = makeItem(title: "Delete", symbol: "trash", action: #selector(deleteMacro(_:)))
                delItem.representedObject = macro.id
                sub.addItem(delItem)

                rowItem.submenu = sub
                manageMenu.addItem(rowItem)
            }
            manageMenu.addItem(.separator())
            manageMenu.addItem(makeItem(title: "Clear All Moves…", symbol: "trash", action: #selector(clearAllMacros)))
            manageItem.submenu = manageMenu
            menu.addItem(manageItem)
        }

        menu.addItem(.separator())

        menu.addItem(makeItem(title: "Setup & Sounds…", symbol: "gearshape", action: #selector(openSetup)))

        let quitItem = makeItem(title: "Quit Lyre", symbol: "power", action: #selector(quitApp))
        quitItem.keyEquivalent = "q"
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)
    }

    // MARK: - Actions (dispatched async so NSMenu finishes dismissing first)

    @objc private func startRecording() {
        DispatchQueue.main.async { [weak self] in self?.model.startRecording() }
    }

    @objc private func stopRecording() {
        DispatchQueue.main.async { [weak self] in self?.model.stopRecording() }
    }

    @objc private func togglePause() {
        DispatchQueue.main.async { [weak self] in self?.model.togglePauseRecording() }
    }

    @objc private func undoLast() {
        DispatchQueue.main.async { [weak self] in self?.model.undoLastRecordedStep() }
    }

    @objc private func lockLastMacro() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let lock = self.model.lockSuggestion else { return }
            self.model.lockLastMacro(to: lock)
        }
    }

    @objc private func openPalette() {
        DispatchQueue.main.async { [weak self] in self?.model.openPalette() }
    }

    @objc private func openSetup() {
        DispatchQueue.main.async { [weak self] in self?.model.showOnboarding() }
    }

    @objc private func relaunchApp() {
        DispatchQueue.main.async { [weak self] in self?.model.relaunchApp() }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func playMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let macro = self.model.macros.first(where: { $0.id == id }) else { return }
            self.model.play(macro)
        }
    }

    @objc private func editMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        DispatchQueue.main.async { [weak self] in self?.model.openStepEditor(macroID: id) }
    }

    @objc private func toggleTiming(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        DispatchQueue.main.async { [weak self] in self?.model.toggleTimingMode(id: id) }
    }

    @objc private func duplicateMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        DispatchQueue.main.async { [weak self] in self?.model.duplicateMacro(id: id, openInEditor: false) }
    }

    @objc private func deleteMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        DispatchQueue.main.async { [weak self] in self?.model.deleteMacro(id: id) }
    }

    @objc private func clearAllMacros() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "Clear all saved moves?"
            alert.informativeText = "This deletes every recorded move from this Mac."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Clear All")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                self.model.clearAllMacros()
            }
        }
    }

    // MARK: - Helpers

    private func makeItem(title: String, symbol: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
            item.image = img.withSymbolConfiguration(cfg)
        }
        return item
    }

    private func applyKeyEquivalent(_ binding: HotkeyBinding, to item: NSMenuItem) {
        guard let eq = keyEquivalentString(for: binding.keyCode) else { return }
        item.keyEquivalent = eq
        var mask: NSEvent.ModifierFlags = []
        for mod in binding.modifiers {
            switch mod {
            case .control: mask.insert(.control)
            case .option: mask.insert(.option)
            case .shift: mask.insert(.shift)
            case .command: mask.insert(.command)
            }
        }
        item.keyEquivalentModifierMask = mask
    }

    private func keyEquivalentString(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 49: return " "
        case 36, 76: return "\r"
        case 48: return "\t"
        case 43: return ","
        case 44: return "/"
        case 47: return "."
        case 41: return ";"
        default:
            let name = HotkeyDisplay.keyName(for: keyCode)
            guard name.count == 1 else { return nil }
            return name.lowercased()
        }
    }

    private func groupedMacros(_ macros: [LyreMacro]) -> [(name: String, macros: [LyreMacro])] {
        var order: [String] = []
        var map: [String: (name: String, items: [LyreMacro])] = [:]
        for macro in macros {
            let info = groupInfo(for: macro)
            if map[info.id] == nil {
                order.append(info.id)
                map[info.id] = (info.name, [])
            }
            map[info.id]?.items.append(macro)
        }
        return order.compactMap { key in
            map[key].map { ($0.name, $0.items) }
        }
    }

    private func groupInfo(for macro: LyreMacro) -> (id: String, name: String) {
        if let bid = macro.scope.lockedBundleID, let name = macro.scope.lockedAppName {
            return (bid, name)
        }
        var counts: [String: (name: String, count: Int)] = [:]
        for step in macro.steps {
            switch step.kind {
            case .click(let c):
                let cur = counts[c.target.bundleID]?.count ?? 0
                counts[c.target.bundleID] = (c.target.appName ?? c.target.bundleID, cur + 1)
            case .keyShortcut(let k):
                if let hint = k.overlayHint {
                    let cur = counts[hint.expectedBundleID]?.count ?? 0
                    counts[hint.expectedBundleID] = (hint.appName, cur + 1)
                }
            case .menuSelect(let m):
                let cur = counts[m.bundleID]?.count ?? 0
                counts[m.bundleID] = (m.appName ?? m.bundleID, cur + 1)
            default:
                break
            }
        }
        if let top = counts.max(by: { $0.value.count < $1.value.count }) {
            return (top.key, top.value.name)
        }
        return ("all-apps", "All Apps")
    }
}
