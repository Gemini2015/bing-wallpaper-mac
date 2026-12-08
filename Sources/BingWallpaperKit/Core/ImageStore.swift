import Foundation

// OWNER: core-fetch task.

/// Saves downloaded wallpapers in the app's support directory.
///
/// Files are named `bing-<dayKey>.jpg` and live in
/// `<support>/wallpapers/` (see `AppPaths.path(forDayKey:)`). macOS remembers
/// the absolute path of the current desktop picture, so this is a stable
/// location rather than a temp directory. Writes are atomic: the file is
/// written next to the destination and renamed into place, so an interrupted
/// update can never leave a truncated JPEG that the wallpaper would point at.
public final class ImageStore: ImageStoring {
    public init(paths: AppPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let fileManager: FileManager

    // MARK: - Saving

    public func saveImageData(_ data: Data, for image: BingImage) throws -> URL {
        guard !data.isEmpty else {
            throw BingError.emptyImageData
        }

        let directory = paths.wallpapersDirectory
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: directory.path,
                NSLocalizedDescriptionKey: "Could not create the wallpaper cache directory at \(directory.path).",
                NSUnderlyingErrorKey: error
            ])
        }

        let destination = paths.path(forDayKey: image.dayKey)
        do {
            // `.atomic` writes a temporary file in the same directory and then
            // renames it, which is exactly what an interrupted download needs.
            try data.write(to: destination, options: [.atomic])
        } catch {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: destination.path,
                NSLocalizedDescriptionKey: "Could not save the wallpaper to \(destination.path).",
                NSUnderlyingErrorKey: error
            ])
        }
        return destination
    }

    // MARK: - Pruning

    /// Keeps the current wallpaper plus the newest files until at most
    /// `maximumCount` wallpapers remain. Never throws: cache maintenance must
    /// not break an otherwise successful update.
    public func pruneSavedImages(keeping current: URL?, maximumCount: Int) {
        let directory = paths.wallpapersDirectory
        let resourceKeys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        // Only ever delete files this store manages.
        let wallpapers = entries.filter { url in
            let name = url.lastPathComponent.lowercased()
            guard name.hasPrefix("bing-"), name.hasSuffix(".jpg") else { return false }
            let isRegularFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            return isRegularFile
        }
        guard !wallpapers.isEmpty else { return }

        let limit = max(1, maximumCount)
        let currentPath = current.map { Self.normalizedPath($0) }

        let newestFirst = wallpapers.sorted { lhs, rhs in
            let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            // Stable tie breaker so pruning is deterministic on fast hardware.
            return lhs.lastPathComponent > rhs.lastPathComponent
        }

        var keep = Set<String>()
        if let currentPath {
            keep.insert(currentPath)
        }
        for url in newestFirst {
            if keep.count >= limit { break }
            keep.insert(Self.normalizedPath(url))
        }

        for url in wallpapers where !keep.contains(Self.normalizedPath(url)) {
            try? fileManager.removeItem(at: url)
        }
    }

    // MARK: - Lookup

    public func savedImageURL(forDayKey dayKey: String) -> URL? {
        let url = paths.path(forDayKey: dayKey)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        return url
    }

    // MARK: - Helpers

    private static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }
}
