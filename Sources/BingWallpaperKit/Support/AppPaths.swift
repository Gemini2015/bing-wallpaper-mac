import Foundation

/// File system layout used by the app. All paths are derived from one support
/// directory so tests can run against a temporary directory.
public struct AppPaths: Equatable, Sendable {
    /// e.g. "~/Library/Application Support/BingWallpaperMac"
    public static let defaultFolderName = "BingWallpaperMac"

    public let supportDirectory: URL

    public init(supportDirectory: URL) {
        self.supportDirectory = supportDirectory
    }

    /// Default layout under the user's Application Support directory.
    public init() {
        self.init(supportDirectory: AppPaths.defaultSupportDirectory())
    }

    public static func defaultSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(defaultFolderName, isDirectory: true)
    }

    public var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    public var wallpapersDirectory: URL { supportDirectory.appendingPathComponent("wallpapers", isDirectory: true) }
    public var lockScreenDirectory: URL { supportDirectory.appendingPathComponent("lock-screen", isDirectory: true) }
    public var logsDirectory: URL { supportDirectory.appendingPathComponent("logs", isDirectory: true) }
    public var logFile: URL { logsDirectory.appendingPathComponent("bingwallpaper.log") }
    public var lockFile: URL { supportDirectory.appendingPathComponent("instance.lock") }
    public var launchAgentFile: URL {
        let launchAgents = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return launchAgents.appendingPathComponent("\(AppInfo.launchAgentLabel).plist")
    }

    /// Create every directory the app writes to.
    public func prepareDirectories() throws {
        let fileManager = FileManager.default
        for directory in [supportDirectory, wallpapersDirectory, lockScreenDirectory, logsDirectory] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    public func path(forDayKey dayKey: String) -> URL {
        wallpapersDirectory.appendingPathComponent("bing-\(dayKey).jpg")
    }
}
