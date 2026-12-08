import Foundation

// OWNER: core-fetch task.

/// Saves downloaded wallpapers in the app's support directory.
public final class ImageStore: ImageStoring {
    public init(paths: AppPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let fileManager: FileManager

    public func saveImageData(_ data: Data, for image: BingImage) throws -> URL {
        throw CocoaError(.fileWriteUnknown)
    }

    public func pruneSavedImages(keeping current: URL?, maximumCount: Int) {
    }

    public func savedImageURL(forDayKey dayKey: String) -> URL? {
        let url = paths.path(forDayKey: dayKey)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }
}
