import Foundation

public enum MacroStoreError: Error, LocalizedError, Sendable {
    case unsupportedSchemaVersion(Int)
    case macroNotFound(UUID)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "This move was saved with a newer format (v\(v)). Please update Lyre."
        case .macroNotFound:
            return "That saved move could not be found."
        }
    }
}

public actor MacroStore {
    public let baseDirectory: URL
    private let macrosDirectory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(baseDirectory: URL? = nil) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            root = appSupport.appendingPathComponent("Lyre", isDirectory: true)
        }
        self.baseDirectory = root
        self.macrosDirectory = root.appendingPathComponent("macros", isDirectory: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: macrosDirectory, withIntermediateDirectories: true)
    }

    public func save(_ macro: LyreMacro) throws {
        try ensureDirectories()
        var updated = macro
        updated.updatedAt = Date()
        let data = try encoder.encode(updated)
        let url = fileURL(for: updated.id)
        try data.write(to: url, options: .atomic)
    }

    public func load(id: UUID) throws -> LyreMacro {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MacroStoreError.macroNotFound(id)
        }
        let data = try Data(contentsOf: url)
        return try decodeAndMigrate(data)
    }

    public func loadAll() throws -> [LyreMacro] {
        try ensureDirectories()
        let contents = try FileManager.default.contentsOfDirectory(
            at: macrosDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        var macros: [LyreMacro] = []
        for url in contents where url.pathExtension == "json" {
            let data = try Data(contentsOf: url)
            if let macro = try? decodeAndMigrate(data) {
                macros.append(macro)
            }
        }
        return macros.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func delete(id: UUID) throws {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    public func deleteAll() throws {
        try ensureDirectories()
        let contents = try FileManager.default.contentsOfDirectory(
            at: macrosDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for url in contents where url.pathExtension == "json" {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func recordRunResult(id: UUID, succeeded: Bool, at date: Date = Date()) throws {
        var macro = try load(id: id)
        macro.health.lastRunAt = date
        if succeeded {
            macro.health.lastSucceededAt = date
            macro.health.failureCount = 0
        } else {
            macro.health.failureCount += 1
        }
        try save(macro)
    }

    public func duplicate(id: UUID) throws -> LyreMacro {
        let original = try load(id: id)
        let now = Date()
        var copy = original
        copy.id = UUID()
        copy.name = "\(original.name) Copy"
        // Clear hotkey on duplicate to avoid immediate collision with the original move.
        copy.trigger.hotkey = nil
        copy.health = MacroHealth()
        copy.createdAt = now
        copy.updatedAt = now
        try save(copy)
        return copy
    }

    public func retargetStep(macroID: UUID, stepID: UUID, newTarget: TargetFingerprint) throws -> LyreMacro {
        var macro = try load(id: macroID)
        guard let idx = macro.steps.firstIndex(where: { $0.id == stepID }) else {
            return macro
        }
        switch macro.steps[idx].kind {
        case .click(var click):
            click.target = newTarget
            macro.steps[idx].kind = .click(click)
        case .waitForElement(var wait):
            wait.target = newTarget
            macro.steps[idx].kind = .waitForElement(wait)
        default:
            break
        }
        macro.health.failureCount = 0
        try save(macro)
        return macro
    }

    private func fileURL(for id: UUID) -> URL {
        macrosDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    private func decodeAndMigrate(_ data: Data) throws -> LyreMacro {
        struct VersionPeek: Decodable { let schemaVersion: Int }
        if let peek = try? decoder.decode(VersionPeek.self, from: data),
           peek.schemaVersion > LyreConstants.currentSchemaVersion {
            throw MacroStoreError.unsupportedSchemaVersion(peek.schemaVersion)
        }
        return try decoder.decode(LyreMacro.self, from: data)
    }
}
