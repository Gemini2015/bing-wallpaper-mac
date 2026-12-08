import Foundation

// MARK: - Logging

public enum LogLevel: String, Comparable, Sendable {
    case debug, info, warn, error

    private var order: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warn: return 2
        case .error: return 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.order < rhs.order }
}

public protocol Logging: AnyObject {
    func log(_ level: LogLevel, _ message: String)
}

public extension Logging {
    func debug(_ message: String) { log(.debug, message) }
    func info(_ message: String) { log(.info, message) }
    func warn(_ message: String) { log(.warn, message) }
    func error(_ message: String) { log(.error, message) }
    func error(_ message: String, error: Error) { log(.error, "\(message): \(error.localizedDescription)") }
}

/// No-op logger, useful for tests and CLI commands.
public final class NullLogger: Logging {
    public init() {}
    public func log(_ level: LogLevel, _ message: String) {}
}

// MARK: - Bing image provider

/// Fetches the image of the day metadata and downloads the raw image bytes.
public protocol ImageProviding: AnyObject {
    /// Ask Bing for the current image of the day in the requested resolution.
    func fetchLatestImage(market: String, resolution: ImageResolution) async throws -> BingImage
    /// Download the raw JPEG bytes for `image`.
    func downloadImageData(for image: BingImage) async throws -> Data
}

// MARK: - Local image storage

/// Stores downloaded wallpapers in a stable location (macOS remembers the file
/// path of the desktop picture, so the file must not live in a temp directory).
public protocol ImageStoring: AnyObject {
    /// Persist `data` and return the file URL of the stored wallpaper.
    func saveImageData(_ data: Data, for image: BingImage) throws -> URL
    /// Delete old wallpapers while keeping at most `maximumCount` files.
    func pruneSavedImages(keeping current: URL?, maximumCount: Int)
    /// The file that was stored for `dayKey` if it still exists.
    func savedImageURL(forDayKey dayKey: String) -> URL?
}

// MARK: - Desktop wallpaper

public struct WallpaperApplyResult: Equatable, Sendable {
    /// Number of displays the wallpaper was requested for.
    public let screenCount: Int
    /// Whether macOS reported the new image for at least one display.
    public let verified: Bool
    /// Paths macOS reports as the current desktop picture (one per display).
    public let appliedPaths: [String]

    public init(screenCount: Int, verified: Bool, appliedPaths: [String]) {
        self.screenCount = screenCount
        self.verified = verified
        self.appliedPaths = appliedPaths
    }
}

/// Applies a local image file as the desktop wallpaper on every display.
public protocol WallpaperApplying: AnyObject {
    @discardableResult
    func applyAllScreens(imageURL: URL) throws -> WallpaperApplyResult
    /// Paths of the current desktop pictures (one per display).
    func currentWallpaperPaths() -> [String]
}

// MARK: - Settings

public protocol SettingsProviding: AnyObject {
    var settings: AppSettings { get }
    /// Mutate and persist settings. Returns the new snapshot.
    @discardableResult
    func update(_ mutate: (inout AppSettings) -> Void) -> AppSettings
    /// Re-read the settings file from disk.
    func reload()
}

// MARK: - Launch at login

public protocol LoginItemControlling: AnyObject {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

// MARK: - Lock screen

public protocol LockScreenSyncing: AnyObject {
    func sync(imageData: Data, image: BingImage) async -> LockScreenSyncOutcome
}

// MARK: - User interface

public enum NoticeKind: Sendable {
    case success, failure, info
}

@MainActor
public protocol Notifying: AnyObject {
    func show(_ kind: NoticeKind, title: String, message: String)
}

@MainActor
public protocol WallpaperSaving: AnyObject {
    /// Present a save panel and copy `sourceURL` to the chosen destination.
    func saveWallpaper(from sourceURL: URL, suggestedName: String, completion: @escaping (Result<URL, Error>) -> Void)
}

// MARK: - Menu model

/// Everything the menu bar menu renders. Built by `AppController` so the menu
/// itself stays a dumb view and can be unit tested.
public struct MenuState: Equatable, Sendable {
    public var copyright: String?
    public var copyrightLink: URL?
    public var imageTitle: String?
    public var dayKey: String?
    public var lastUpdated: Date?
    public var lastUpdatedText: String?
    public var launchAtLogin: Bool
    public var syncLockScreen: Bool
    public var hasCurrentWallpaper: Bool
    public var isUpdating: Bool
    public var statusMessage: String?
    public var version: String

    public init(
        copyright: String? = nil,
        copyrightLink: URL? = nil,
        imageTitle: String? = nil,
        dayKey: String? = nil,
        lastUpdated: Date? = nil,
        lastUpdatedText: String? = nil,
        launchAtLogin: Bool = true,
        syncLockScreen: Bool = true,
        hasCurrentWallpaper: Bool = false,
        isUpdating: Bool = false,
        statusMessage: String? = nil,
        version: String = AppInfo.version
    ) {
        self.copyright = copyright
        self.copyrightLink = copyrightLink
        self.imageTitle = imageTitle
        self.dayKey = dayKey
        self.lastUpdated = lastUpdated
        self.lastUpdatedText = lastUpdatedText
        self.launchAtLogin = launchAtLogin
        self.syncLockScreen = syncLockScreen
        self.hasCurrentWallpaper = hasCurrentWallpaper
        self.isUpdating = isUpdating
        self.statusMessage = statusMessage
        self.version = version
    }
}

public enum MenuAction: String, Equatable, Sendable {
    case update
    case saveWallpaper
    case openCopyright
    case toggleLaunchAtLogin
    case toggleSyncLockScreen
    case quit
}

public struct MenuItemSpec: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case action(MenuAction)
        case separator
        /// Greyed out informational row.
        case info
    }

    public var kind: Kind
    public var title: String
    public var isEnabled: Bool
    public var isChecked: Bool
    public var toolTip: String?

    public init(kind: Kind, title: String, isEnabled: Bool = true, isChecked: Bool = false, toolTip: String? = nil) {
        self.kind = kind
        self.title = title
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.toolTip = toolTip
    }
}

/// Pure menu construction, shared by the status item menu and `--dump-menu`.
public enum MenuBuilder {
    public static let updateTitle = "Update Now"
    public static let saveTitle = "Save Wallpaper…"
    public static let launchAtLoginTitle = "Launch at Login"
    public static let syncLockScreenTitle = "Sync Lock Screen"
    public static let quitTitle = "Quit Bing Wallpaper"

    /// Build the menu contents for the given state.
    public static func items(for state: MenuState) -> [MenuItemSpec] {
        var items: [MenuItemSpec] = []

        // Copyright / source line: clicking it opens the Bing page about the image.
        let copyrightTitle: String
        if let copyright = state.copyright, !copyright.isEmpty {
            copyrightTitle = copyright
        } else {
            copyrightTitle = state.isUpdating ? "Fetching Bing's image of the day…" : "Bing Wallpaper"
        }
        items.append(MenuItemSpec(
            kind: .action(.openCopyright),
            title: copyrightTitle,
            isEnabled: state.copyrightLink != nil,
            toolTip: state.copyrightLink.map { "Open \($0.absoluteString)" } ?? "No source link yet"
        ))

        if let title = state.imageTitle, !title.isEmpty {
            items.append(MenuItemSpec(kind: .info, title: title))
        }
        if let dayKey = state.dayKey, !dayKey.isEmpty {
            items.append(MenuItemSpec(kind: .info, title: "Image of the day: \(dayKey)"))
        }
        if let updated = state.lastUpdatedText, !updated.isEmpty {
            items.append(MenuItemSpec(kind: .info, title: "Last updated: \(updated)"))
        }
        if let status = state.statusMessage, !status.isEmpty {
            items.append(MenuItemSpec(kind: .info, title: status))
        }

        items.append(MenuItemSpec(kind: .separator, title: ""))

        items.append(MenuItemSpec(
            kind: .action(.update),
            title: state.isUpdating ? "Updating…" : MenuBuilder.updateTitle,
            isEnabled: !state.isUpdating
        ))
        items.append(MenuItemSpec(
            kind: .action(.saveWallpaper),
            title: saveTitle,
            isEnabled: state.hasCurrentWallpaper
        ))

        items.append(MenuItemSpec(kind: .separator, title: ""))

        items.append(MenuItemSpec(
            kind: .action(.toggleLaunchAtLogin),
            title: launchAtLoginTitle,
            isChecked: state.launchAtLogin
        ))
        items.append(MenuItemSpec(
            kind: .action(.toggleSyncLockScreen),
            title: syncLockScreenTitle,
            isChecked: state.syncLockScreen,
            toolTip: "macOS shows the desktop wallpaper on the lock screen; enabling this keeps a copy in sync"
        ))

        items.append(MenuItemSpec(kind: .separator, title: ""))
        items.append(MenuItemSpec(kind: .action(.quit), title: quitTitle))
        return items
    }

    /// Renders the menu as plain text (used by `--dump-menu` and tests).
    public static func describe(_ items: [MenuItemSpec]) -> String {
        items.map { item in
            switch item.kind {
            case .separator:
                return "---"
            case .info:
                return "    \(item.title)"
            case .action(let action):
                var line = item.isChecked ? "[x] " : "[ ] "
                line += "\(item.title)  <\(action.rawValue)>"
                line += item.isEnabled ? "" : "  (disabled)"
                return line
            }
        }.joined(separator: "\n")
    }
}

// MARK: - Menu bar view

@MainActor
public protocol MenuBarControlling: AnyObject {
    func update(_ state: MenuState)
    /// Plain-text description of the current menu (for `--dump-menu`).
    func debugMenuDescription() -> String
}

@MainActor
public protocol MenuBarActionHandling: AnyObject {
    func menuDidRequestUpdate()
    func menuDidRequestSaveWallpaper()
    func menuDidRequestOpenCopyrightLink()
    func menuDidSetLaunchAtLogin(_ enabled: Bool)
    func menuDidSetSyncLockScreen(_ enabled: Bool)
    func menuDidRequestQuit()
}
