import Foundation

// OWNER: core-fetch task.

/// Applies an image file as the desktop wallpaper on every connected display.
public final class WallpaperService: WallpaperApplying {
    public init() {}

    @discardableResult
    public func applyAllScreens(imageURL: URL) throws -> WallpaperApplyResult {
        throw CocoaError(.fileNoSuchFile)
    }

    public func currentWallpaperPaths() -> [String] {
        []
    }
}
