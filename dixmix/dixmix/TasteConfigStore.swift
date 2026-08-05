import Foundation

/// Loads / seeds / resets the user-editable ``TasteConfig`` at
/// `…/Application Support/dixmix/taste.json`.
enum TasteConfigStore {
    /// The config file path.
    static var fileURL: URL { AppPaths.support.appendingPathComponent("taste.json") }

    /// Load the effective config. On first run (file absent) the shipped
    /// defaults are written, then loaded — so the file always exists after the
    /// first call and edits round-trip.
    static func load() throws -> TasteConfig {
        let url = fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try write(TasteConfig.defaultConfig)
        }
        let config: TasteConfig
        do {
            config = try JSON.read(TasteConfig.self, from: url)
        } catch {
            throw DixmixError(
                code: "config_invalid",
                message: "Could not parse \(url.path): \(error). Fix or delete the file to restore defaults."
            )
        }
        // Back-fill blocks added after a config file was first written, so their
        // settings become visible + editable in the file rather than silently
        // defaulted. Each is independent: an old file gains only what it lacks.
        var migrated = config
        var changed = false
        if migrated.ratings == nil { migrated.ratings = .default; changed = true }
        if migrated.rotation == nil { migrated.rotation = .default; changed = true }
        if migrated.genreScreen == nil { migrated.genreScreen = .default; changed = true }
        if migrated.playlist == nil { migrated.playlist = .default; changed = true }
        if changed {
            try? write(migrated)
            return migrated
        }
        return config
    }

    /// Overwrite the file with the shipped defaults and return them.
    @discardableResult
    static func resetToDefaults() throws -> TasteConfig {
        try write(TasteConfig.defaultConfig)
        return TasteConfig.defaultConfig
    }

    private static func write(_ config: TasteConfig) throws {
        do {
            try JSON.write(config, to: fileURL)
        } catch {
            throw DixmixError(code: "config_write_failed", message: "Could not write \(fileURL.path): \(error)")
        }
    }
}
