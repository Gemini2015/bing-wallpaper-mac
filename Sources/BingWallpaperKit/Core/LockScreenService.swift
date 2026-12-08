import Foundation

// OWNER: settings-startup task.

/// Keeps the lock screen in sync with the desktop wallpaper.
public final class LockScreenService: LockScreenSyncing {
    public init(paths: AppPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let fileManager: FileManager

    public func sync(imageData: Data, image: BingImage) async -> LockScreenSyncOutcome {
        .skipped("Lock screen sync is not implemented yet")
    }
}
