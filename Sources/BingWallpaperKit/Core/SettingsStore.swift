import Foundation

// OWNER: settings-startup task.

/// JSON backed settings file in the support directory.
public final class SettingsStore: SettingsProviding {
    public init(paths: AppPaths, fileManager: FileManager = .default, logger: Logging = NullLogger()) {
        self.paths = paths
        self.fileManager = fileManager
        self.logger = logger
        self.snapshot = AppSettings()
    }

    private let paths: AppPaths
    private let fileManager: FileManager
    private let logger: Logging
    private var snapshot: AppSettings

    public var settings: AppSettings { snapshot }

    @discardableResult
    public func update(_ mutate: (inout AppSettings) -> Void) -> AppSettings {
        mutate(&snapshot)
        return snapshot
    }

    public func reload() {
    }
}
