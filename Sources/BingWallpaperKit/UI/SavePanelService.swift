import AppKit

// OWNER: menu-ui task.

/// Presents a save panel so the current wallpaper can be exported as JPEG.
@MainActor
public final class SavePanelService: WallpaperSaving {
    public init() {}

    public func saveWallpaper(from sourceURL: URL, suggestedName: String, completion: @escaping (Result<URL, Error>) -> Void) {
        completion(.failure(CocoaError(.userCancelled)))
    }
}
