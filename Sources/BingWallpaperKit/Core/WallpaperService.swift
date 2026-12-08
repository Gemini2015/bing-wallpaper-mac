import AppKit
import Foundation

// OWNER: core-fetch task.

/// Errors that can be shown to the user when the desktop picture cannot be set.
public enum WallpaperError: Error, LocalizedError, Equatable {
    /// The image file is missing (e.g. the cache was cleaned by hand).
    case imageNotFound(String)
    /// The image file exists but cannot be read by this process.
    case imageNotReadable(String)
    /// `NSScreen.screens` is empty, which happens over SSH or in a headless
    /// session where there is no display to apply a wallpaper to.
    case noDisplays

    public var errorDescription: String? {
        switch self {
        case .imageNotFound(let path):
            return "The wallpaper image does not exist: \(path)"
        case .imageNotReadable(let path):
            return "The wallpaper image cannot be read: \(path)"
        case .noDisplays:
            return "No displays are connected; the wallpaper could not be applied."
        }
    }
}

/// Applies an image file as the desktop wallpaper on every connected display.
///
/// `NSWorkspace.setDesktopImageURL(_:for:options:)` is the only supported API.
/// On current macOS versions it reports success before the change is actually
/// visible and `NSWorkspace.desktopImageURL(for:)` lags behind by a second or
/// two, so after applying we poll it before claiming the change was verified.
public final class WallpaperService: WallpaperApplying {
    public init() {}

    // MARK: - Configuration

    /// "Fill"-style look: scale proportionally (never distort) and allow the
    /// overflow to be clipped, so a 16:9 image covers a 16:10 display edge to
    /// edge and macOS crops a little off the top/bottom instead of leaving
    /// bars. The same combination (`imageScaling = 3`, `allowClipping = 1`) is
    /// what macOS reports for the system's own "fill screen" desktop picture.
    public static let fillOptions: [NSWorkspace.DesktopImageOptionKey: Any] = [
        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
        .allowClipping: true
    ]

    /// How long `applyAllScreens` waits for macOS to report the new picture.
    public static let verificationTimeout: TimeInterval = 6
    /// Delay between two `desktopImageURL(for:)` polls.
    public static let verificationPollInterval: TimeInterval = 0.1

    // MARK: - WallpaperApplying

    @discardableResult
    public func applyAllScreens(imageURL: URL) throws -> WallpaperApplyResult {
        let fileURL = imageURL.standardizedFileURL
        try validate(imageURL: fileURL)

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw WallpaperError.noDisplays
        }

        let options = WallpaperService.fillOptions
        for screen in screens {
            // Throwing API on the current SDK (the older `error:` variant is
            // unavailable); a failure here aborts before we touch later screens.
            try NSWorkspace.shared.setDesktopImageURL(fileURL, for: screen, options: options)
        }

        let target = WallpaperService.comparablePath(fileURL)
        let verified = waitUntilDesktopImageIsCurrent(target, screens: screens)
        if !verified {
            NSLog(
                "[BingWallpaper] macOS did not report %@ as the desktop picture within %.0fs",
                fileURL.path,
                WallpaperService.verificationTimeout
            )
        }

        // Report whatever macOS currently says, one entry per display.
        return WallpaperApplyResult(
            screenCount: screens.count,
            verified: verified,
            appliedPaths: currentWallpaperPaths()
        )
    }

    public func currentWallpaperPaths() -> [String] {
        NSScreen.screens.map { screen in
            NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? ""
        }
    }

    // MARK: - Helpers

    private func validate(imageURL: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: imageURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw WallpaperError.imageNotFound(imageURL.path)
        }
        guard FileManager.default.isReadableFile(atPath: imageURL.path) else {
            throw WallpaperError.imageNotReadable(imageURL.path)
        }
    }

    /// Poll `desktopImageURL(for:)` until every display reports `target`.
    private func waitUntilDesktopImageIsCurrent(_ target: String, screens: [NSScreen]) -> Bool {
        let deadline = Date().addingTimeInterval(WallpaperService.verificationTimeout)
        while true {
            if allScreensReport(target, screens: screens) {
                return true
            }
            guard Date() < deadline else {
                return false
            }
            // Runs the current thread's run loop (works on the main thread and
            // on the background thread the self test applies from), so AppKit
            // gets a chance to propagate the change while we wait.
            RunLoop.current.run(until: Date().addingTimeInterval(WallpaperService.verificationPollInterval))
        }
    }

    private func allScreensReport(_ target: String, screens: [NSScreen]) -> Bool {
        !screens.isEmpty && screens.allSatisfy { screen in
            guard let currentURL = NSWorkspace.shared.desktopImageURL(for: screen) else { return false }
            return WallpaperService.comparablePath(currentURL) == target
        }
    }

    /// Paths are compared after standardising and resolving symlinks: the
    /// system may report `/private/var/...` for a file that was set as
    /// `/var/...` (the self test uses a directory under `/tmp`).
    private static func comparablePath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
