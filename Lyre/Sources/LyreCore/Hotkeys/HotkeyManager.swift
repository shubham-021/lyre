import AppKit
import Carbon
import Foundation

public struct HotkeyConflict: Sendable, Equatable {
    public enum Source: String, Sendable {
        case lyreMacro
        case systemShortcut
        case appMenuBar
    }

    public let source: Source
    public let description: String

    public init(source: Source, description: String) {
        self.source = source
        self.description = description
    }
}

/// Honest conflict checker (macOS offers no public API to enumerate Raycast/Alfred/Discord global hotkeys).
public enum HotkeyConflictChecker {
    private static let reservedSystemChords: [(HotkeyBinding, String)] = [
        (HotkeyBinding(keyCode: 49, modifiers: [.command]), "Spotlight / Launcher (⌘Space)"),
        (HotkeyBinding(keyCode: 48, modifiers: [.command]), "App Switcher (⌘Tab)"),
        (HotkeyBinding(keyCode: 8, modifiers: [.command]), "Copy (⌘C)"),
        (HotkeyBinding(keyCode: 9, modifiers: [.command]), "Paste (⌘V)"),
        (HotkeyBinding(keyCode: 7, modifiers: [.command]), "Cut (⌘X)"),
        (HotkeyBinding(keyCode: 12, modifiers: [.command]), "Quit (⌘Q)"),
        (HotkeyBinding(keyCode: 13, modifiers: [.command]), "Close Window (⌘W)"),
        (HotkeyBinding(keyCode: 4, modifiers: [.command]), "Hide App (⌘H)"),
        (HotkeyBinding(keyCode: 6, modifiers: [.command]), "Undo (⌘Z)"),
        (LyreConstants.recordHotkey, "Lyre Record / Emergency Stop (⌃⌥⌘.)"),
    ]

    public static func conflicts(
        for candidate: HotkeyBinding,
        excludingMacroID: UUID? = nil,
        existingMacros: [LyreMacro],
        paletteHotkey: HotkeyBinding? = nil,
        targetAppBundleID: String? = nil,
        checkAppMenuBar: Bool = true
    ) -> [HotkeyConflict] {
        var found: [HotkeyConflict] = []

        if let paletteHotkey, paletteHotkey == candidate {
            found.append(HotkeyConflict(source: .lyreMacro, description: "Already used for Lyre Palette."))
        }

        for macro in existingMacros where macro.id != excludingMacroID {
            if macro.trigger.hotkey == candidate {
                found.append(HotkeyConflict(source: .lyreMacro, description: "Already used by \"\(macro.name)\"."))
            }
        }

        for (sys, label) in reservedSystemChords where sys == candidate {
            found.append(HotkeyConflict(source: .systemShortcut, description: "Conflicts with macOS \(label)."))
        }

        if checkAppMenuBar,
           let bid = targetAppBundleID,
           let app = AXHelpers.primaryRunningApp(bundleID: bid),
           let keyChar = keyChar(for: candidate.keyCode) {
            let shortcuts = AXHelpers.menuBarShortcuts(for: app.processIdentifier)
            let candSet = Set(candidate.modifiers)
            for s in shortcuts where s.cmdChar == keyChar && Set(s.modifiers) == candSet {
                found.append(HotkeyConflict(
                    source: .appMenuBar,
                    description: "Matches \(app.localizedName ?? bid) menu item \"\(s.title)\"."
                ))
            }
        }

        return found
    }

    private static func keyChar(for keyCode: UInt16) -> String? {
        let map: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
            34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 43: ",", 44: "/", 45: "N", 46: "M",
        ]
        return map[keyCode]
    }
}

public final class HotkeyManager: @unchecked Sendable {
    public enum Action: Sendable {
        case openPalette
        case toggleRecording
        case runMacro(UUID)
    }

    private let lock = NSLock()
    private var eventHandlerRef: EventHandlerRef?
    private var registeredRefs: [UInt32: (ref: EventHotKeyRef, action: Action)] = [:]
    private var nextID: UInt32 = 1
    private var allMacros: [LyreMacro] = []
    private var paletteHotkey: HotkeyBinding?
    private var activeAppObserver: NSObjectProtocol?
    private var suspended = false

    public var onTrigger: (@Sendable (Action) -> Void)?

    public init() {}

    deinit {
        unregisterAll()
        if let obs = activeAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
        }
    }

    public func install() {
        guard eventHandlerRef == nil else { return }

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }
                mgr.handleHotKey(id: hotKeyID.id)
                return noErr
            },
            1,
            &spec,
            selfPtr,
            &eventHandlerRef
        )
        if status != noErr {
            return
        }

        activeAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.refreshRegistrations(frontmostBundleID: app?.bundleIdentifier)
        }
    }

    public func configure(macros: [LyreMacro], paletteHotkey: HotkeyBinding?) {
        lock.lock()
        allMacros = macros
        self.paletteHotkey = paletteHotkey
        lock.unlock()
        refreshRegistrations(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    public func setSuspended(_ isSuspended: Bool) {
        lock.lock()
        let changed = suspended != isSuspended
        suspended = isSuspended
        lock.unlock()
        guard changed else { return }

        // Unregister Carbon hotkeys while suspended so recording captures user shortcuts cleanly
        // and CGEventTap emergency chords (⌃⌥⌘.) aren't swallowed upstream.
        if Thread.isMainThread {
            refreshRegistrations(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.refreshRegistrations(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            }
        }
    }

    public func refreshRegistrations(frontmostBundleID: String?) {
        unregisterAll()

        lock.lock()
        let isSuspended = suspended
        let macros = allMacros
        let palette = paletteHotkey
        lock.unlock()

        guard !isSuspended else { return }

        register(binding: LyreConstants.recordHotkey, action: .toggleRecording)
        if let palette {
            register(binding: palette, action: .openPalette)
        }

        for macro in macros {
            guard let binding = macro.trigger.hotkey else { continue }
            switch macro.scope.kind {
            case .systemFlow:
                register(binding: binding, action: .runMacro(macro.id))
            case .appAction:
                // Register only while target app is active to avoid cross-app shortcut collisions.
                if let locked = macro.scope.lockedBundleID, locked == frontmostBundleID {
                    register(binding: binding, action: .runMacro(macro.id))
                }
            }
        }
    }

    private func register(binding: HotkeyBinding, action: Action) {
        lock.lock()
        let id = nextID
        nextID += 1
        lock.unlock()

        let carbonMods = binding.modifiers.reduce(UInt32(0)) { acc, mod in
            switch mod {
            case .command: return acc | UInt32(cmdKey)
            case .option: return acc | UInt32(optionKey)
            case .shift: return acc | UInt32(shiftKey)
            case .control: return acc | UInt32(controlKey)
            }
        }
        let hotKeyID = EventHotKeyID(signature: 0x4C59_5245, id: id)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(binding.keyCode),
            carbonMods,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr, let hotKeyRef {
            lock.lock()
            registeredRefs[id] = (hotKeyRef, action)
            lock.unlock()
        }
    }

    private func unregisterAll() {
        lock.lock()
        let refs = registeredRefs.values.map(\.ref)
        registeredRefs.removeAll()
        lock.unlock()
        for ref in refs {
            UnregisterEventHotKey(ref)
        }
    }

    private func handleHotKey(id: UInt32) {
        lock.lock()
        let isSuspended = suspended
        let entry = registeredRefs[id]
        let callback = onTrigger
        lock.unlock()
        guard !isSuspended, let entry else { return }
        callback?(entry.action)
    }
}
