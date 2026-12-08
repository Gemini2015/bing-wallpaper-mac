import Foundation

// OWNER: settings-startup task.

/// JSON backed settings file in the support directory.
///
/// The menu bar app and the command line helpers can access the same file from
/// different threads (and different processes), therefore:
///  * every read/modify/write goes through an `NSLock` so one process never
///    observes a partially applied `update`, and
///  * the file is written atomically (`.atomic`), so a reader never sees a
///    half written document even if the app is terminated mid save.
///
/// A missing file is normal (first launch) and falls back to `AppSettings()`;
/// an unreadable or corrupt file is kept aside as `settings.json.broken` so it
/// can be inspected later, and the store keeps working with defaults. Settings
/// must never prevent the app from starting.
public final class SettingsStore: SettingsProviding {
    public init(paths: AppPaths, fileManager: FileManager = .default, logger: Logging = NullLogger()) {
        self.paths = paths
        self.fileManager = fileManager
        self.logger = logger
        self.lock = NSLock()
        self.snapshot = AppSettings()
        // Write out the defaults on first launch so the file exists and users
        // (and the CLI helpers) always have something inspectable on disk.
        self.snapshot = readFromDisk(materializingDefaults: true)
    }

    private let paths: AppPaths
    private let fileManager: FileManager
    private let logger: Logging
    private let lock: NSLock
    private var snapshot: AppSettings

    // MARK: - SettingsProviding

    public var settings: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    /// Mutates the current settings, persists the result and returns the new
    /// snapshot. Persistence errors are logged, never thrown: the in-memory
    /// value is still authoritative for this run.
    @discardableResult
    public func update(_ mutate: (inout AppSettings) -> Void) -> AppSettings {
        lock.lock()
        defer { lock.unlock() }
        mutate(&snapshot)
        let updated = snapshot
        persist(updated)
        return updated
    }

    /// Re-reads the settings file from disk, discarding unsaved in-memory state.
    public func reload() {
        lock.lock()
        defer { lock.unlock() }
        snapshot = readFromDisk(materializingDefaults: false)
    }

    // MARK: - Disk access

    /// Reads and decodes `settingsFile`. Never throws; the caller decides what
    /// to do with the fallback. Must be called with `lock` held (or from `init`).
    private func readFromDisk(materializingDefaults: Bool) -> AppSettings {
        let fileURL = paths.settingsFile
        guard fileManager.fileExists(atPath: fileURL.path) else {
            logger.info("No settings file at \(fileURL.path), using defaults")
            let defaults = AppSettings()
            if materializingDefaults {
                persist(defaults)
            }
            return defaults
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(AppSettings.self, from: data)
            logger.debug("Loaded settings from \(fileURL.path)")
            return decoded
        } catch {
            // Corrupt JSON, or a file we cannot read (permissions, I/O error).
            // Keep it around for troubleshooting and carry on with defaults.
            logger.warn("Could not read settings at \(fileURL.path): \(error.localizedDescription) Using defaults.")
            moveBrokenFileAside(fileURL)
            return AppSettings()
        }
    }

    /// Saves `settings` atomically. Must be called with `lock` held.
    private func persist(_ settings: AppSettings) {
        let fileURL = paths.settingsFile
        do {
            // --support-dir can point anywhere, so never assume the directory
            // exists just because the app has been launched before.
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: fileURL, options: .atomic)
            logger.debug("Saved settings to \(fileURL.path)")
        } catch {
            logger.error("Could not save settings to \(fileURL.path): \(error.localizedDescription)")
        }
    }

    /// Best effort quarantine of a settings file that cannot be decoded, as
    /// `settings.json.broken` next to it. A previous broken file is replaced.
    private func moveBrokenFileAside(_ fileURL: URL) {
        // settings.json -> settings.json.broken
        let brokenURL = fileURL.appendingPathExtension("broken")
        do {
            if fileManager.fileExists(atPath: brokenURL.path) {
                try fileManager.removeItem(at: brokenURL)
            }
            try fileManager.moveItem(at: fileURL, to: brokenURL)
            logger.warn("Kept the unreadable settings file as \(brokenURL.path)")
        } catch {
            logger.warn("Could not move the unreadable settings file aside: \(error.localizedDescription)")
        }
    }
}
