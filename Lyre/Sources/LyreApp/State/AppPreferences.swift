import AppKit
import Foundation
import LyreCore

enum HotkeyDisplay {
    static let safePalettePresets: [(label: String, binding: HotkeyBinding)] = [
        ("⌃⌥Space", HotkeyBinding(keyCode: 49, modifiers: [.control, .option])),
        ("⌥⇧Space", HotkeyBinding(keyCode: 49, modifiers: [.option, .shift])),
        ("⌃⇧Space", HotkeyBinding(keyCode: 49, modifiers: [.control, .shift])),
    ]

    static func string(for binding: HotkeyBinding) -> String {
        let mods = binding.modifiers.sorted { $0.sortOrder < $1.sortOrder }.map(\.symbol).joined()
        return "\(mods)\(keyName(for: binding.keyCode))"
    }

    static func keyName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36, 76: return "⏎"
        case 48: return "⇥"
        case 51: return "⌫"
        case 53: return "Esc"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 29: return "0"
        case 31: return "O"
        case 32: return "U"
        case 34: return "I"
        case 35: return "P"
        case 37: return "L"
        case 38: return "J"
        case 40: return "K"
        case 41: return ";"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        default: return "Key\(keyCode)"
        }
    }
}

@MainActor
final class AppPreferences: ObservableObject {
    private enum Keys {
        static let hasCompletedOnboarding = "lyre.hasCompletedOnboarding"
        static let paletteHotkey = "lyre.paletteHotkey"
        static let soundsEnabled = "lyre.soundsEnabled"
        static let soundChoices = "lyre.soundChoices"
        static let hideHoverWarning = "lyre.hideHoverWarning"
    }

    private let defaults: UserDefaults

    @Published var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    @Published var paletteHotkey: HotkeyBinding? {
        didSet {
            if let paletteHotkey, let data = try? JSONEncoder().encode(paletteHotkey) {
                defaults.set(data, forKey: Keys.paletteHotkey)
            } else {
                defaults.removeObject(forKey: Keys.paletteHotkey)
            }
        }
    }

    @Published var soundsEnabled: Bool {
        didSet { defaults.set(soundsEnabled, forKey: Keys.soundsEnabled) }
    }

    @Published var soundChoices: [String: SoundChoice] {
        didSet {
            if let data = try? JSONEncoder().encode(soundChoices) {
                defaults.set(data, forKey: Keys.soundChoices)
            }
        }
    }

    @Published var hideHoverWarning: Bool {
        didSet { defaults.set(hideHoverWarning, forKey: Keys.hideHoverWarning) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        if let data = defaults.data(forKey: Keys.paletteHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyBinding.self, from: data) {
            self.paletteHotkey = decoded
        } else {
            self.paletteHotkey = nil
        }
        self.soundsEnabled = defaults.bool(forKey: Keys.soundsEnabled)
        if let data = defaults.data(forKey: Keys.soundChoices),
           let decoded = try? JSONDecoder().decode([String: SoundChoice].self, from: data) {
            self.soundChoices = decoded
        } else {
            self.soundChoices = [:]
        }
        self.hideHoverWarning = defaults.bool(forKey: Keys.hideHoverWarning)
    }

    func soundChoice(for event: SoundEvent) -> SoundChoice {
        soundChoices[event.rawValue] ?? .system(event.defaultSystemSound)
    }

    func setSoundChoice(_ choice: SoundChoice, for event: SoundEvent) {
        var copy = soundChoices
        copy[event.rawValue] = choice
        soundChoices = copy
    }
}
