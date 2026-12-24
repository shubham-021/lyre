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

        // Native NSMenu keeps auto-hidden macOS menu bars pinned open until dismissed.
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
            menu.addItem(makeItem(title: "Allow Accessibility…", symbol: "lock.shield", action: #selector(openSetup)))
        } else if model.needsRelaunchForInput {
            menu.addItem(makeItem(title: "Relaunch to Wake Stop Shortcuts", symbol: "arrow.clockwise", action: #selector(relaunchApp)))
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
            menu.addItem(makeItem(title: "Reset Recording", symbol: "arrow.counterclockwise", action: #selector(resetRecording)))

            let saveItem = makeItem(title: "Save Recording", symbol: "checkmark.circle.fill", action: #selector(stopRecording))
            saveItem.keyEquivalent = "."
            saveItem.keyEquivalentModifierMask = [.control, .option, .command]
            menu.addItem(saveItem)

            menu.addItem(makeItem(title: "Discard Recording", symbol: "xmark.circle", action: #selector(discardRecording)))
        } else {
            let recordItem = makeItem(title: "Record Move", symbol: "record.circle", action: #selector(startRecording))
            recordItem.isEnabled = model.axTrusted && !model.needsRelaunchForInput
            recordItem.keyEquivalent = "."
            recordItem.keyEquivalentModifierMask = [.control, .option, .command]
            menu.addItem(recordItem)

            if let lock = model.lockSuggestion {
                menu.addItem(makeItem(
                    title: "Lock Last Move to \(lock.appName)",
                    symbol: "scope",
                    action: #selector(lockLastMacro)
                ))
            }
        }

        let paletteItem = makeItem(title: "Open Palette…", symbol: "magnifyingglass", action: #selector(openPalette))
        if let hk = model.preferences.paletteHotkey {
            applyKeyEquivalent(hk, to: paletteItem)
        }
        menu.addItem(paletteItem)

        menu.addItem(makeItem(title: "Open Lyre Studio…", symbol: "macwindow.on.rectangle", action: #selector(openStudio)))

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

    @objc private func resetRecording() {
        DispatchQueue.main.async { [weak self] in self?.model.resetRecording() }
    }

    @objc private func discardRecording() {
        DispatchQueue.main.async { [weak self] in self?.model.discardRecording() }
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

    @objc private func openStudio() {
        DispatchQueue.main.async { [weak self] in self?.model.openStudio() }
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
}
