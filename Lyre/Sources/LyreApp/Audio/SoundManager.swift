import AppKit
import Foundation
import UniformTypeIdentifiers

enum SoundEvent: String, CaseIterable, Identifiable, Codable {
    case captured
    case done
    case snag

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captured: return "Captured"
        case .done: return "Finished"
        case .snag: return "Snag / Stop"
        }
    }

    var defaultSystemSound: String {
        switch self {
        case .captured: return "Tink"
        case .done: return "Glass"
        case .snag: return "Basso"
        }
    }
}

struct SoundChoice: Codable, Equatable {
    enum Source: String, Codable {
        case system
        case customFile
    }

    var source: Source
    var systemName: String
    var customFileName: String?
    var displayName: String

    static func system(_ name: String) -> SoundChoice {
        SoundChoice(source: .system, systemName: name, customFileName: nil, displayName: name)
    }
}

@MainActor
final class SoundManager {
    static let systemSoundNames: [String] = [
        "Tink", "Pop", "Glass", "Ping", "Purr", "Hero", "Submarine", "Bottle", "Blow", "Funk", "Basso", "Sosumi",
    ]

    private let soundsDir: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.soundsDir = appSupport.appendingPathComponent("Lyre/sounds", isDirectory: true)
    }

    func play(_ event: SoundEvent, choice: SoundChoice, enabled: Bool) {
        guard enabled else { return }
        playPreview(choice)
    }

    func playPreview(_ choice: SoundChoice) {
        switch choice.source {
        case .system:
            if let sound = NSSound(named: NSSound.Name(choice.systemName)) {
                sound.volume = 0.45
                sound.play()
            }
        case .customFile:
            guard let fileName = choice.customFileName else { return }
            let url = soundsDir.appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: url.path),
                  let sound = NSSound(contentsOf: url, byReference: false)
            else {
                NSSound(named: NSSound.Name(choice.systemName))?.play()
                return
            }
            sound.volume = 0.65
            sound.play()
        }
    }

    func importCustomSound(for event: SoundEvent, replacing oldFileName: String?) -> (choice: SoundChoice, warning: String?)? {
        let panel = NSOpenPanel()
        panel.title = "Choose audio for \(event.title)"
        panel.prompt = "Use Sound"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio, .wav, .aiff, .mp3, .mpeg4Audio]

        guard panel.runModal() == .OK, let srcURL = panel.url else {
            return nil
        }

        do {
            try FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
            let ext = srcURL.pathExtension.isEmpty ? "wav" : srcURL.pathExtension
            let destName = "\(event.rawValue)-\(UUID().uuidString).\(ext)"
            let destURL = soundsDir.appendingPathComponent(destName)
            try FileManager.default.copyItem(at: srcURL, to: destURL)

            if let oldFileName {
                let oldURL = soundsDir.appendingPathComponent(oldFileName)
                try? FileManager.default.removeItem(at: oldURL)
            }

            let duration = NSSound(contentsOf: destURL, byReference: false)?.duration ?? 0
            let warning: String? = duration > 3.0
                ? String(format: "Clip is %.1fs long — short cues (<3s) feel snappier.", duration)
                : nil

            let display = srcURL.deletingPathExtension().lastPathComponent
            let choice = SoundChoice(
                source: .customFile,
                systemName: event.defaultSystemSound,
                customFileName: destName,
                displayName: display
            )
            return (choice, warning)
        } catch {
            return nil
        }
    }

    func removeCustomFile(named fileName: String?) {
        guard let fileName else { return }
        let url = soundsDir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }
}
