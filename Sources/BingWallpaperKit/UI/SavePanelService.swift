import AppKit
import UniformTypeIdentifiers

// OWNER: menu-ui task.

/// Presents a save panel so the current wallpaper can be exported as JPEG.
///
/// The app is an `LSUIElement` accessory with no windows, so the service has to
/// activate the process before showing the panel; otherwise the panel can open
/// behind the frontmost application. The copy itself is a plain file-system
/// copy so the exported JPEG is byte-for-byte identical to the downloaded image.
@MainActor
public final class SavePanelService: WallpaperSaving {
    /// Keeps the (asynchronous) save panel alive until the user answers it.
    private var panel: NSSavePanel?

    public init() {}

    public func saveWallpaper(
        from sourceURL: URL,
        suggestedName: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            completion(.failure(CocoaError(.fileNoSuchFile)))
            return
        }

        let panel = NSSavePanel()
        panel.title = "Save current wallpaper"
        panel.message = "Choose where to save the current Bing image as a JPEG."
        panel.prompt = "Save"
        panel.nameFieldLabel = "Save As:"
        panel.nameFieldStringValue = Self.sanitizedFileName(suggestedName)
        panel.allowedContentTypes = [UTType.jpeg]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.showsTagField = false
        self.panel = panel

        // The panel belongs to an accessory app with no windows: bring the
        // process forward so the panel is visible and receives keyboard input.
        NSApp?.activate(ignoringOtherApps: true)

        panel.begin { [weak self] response in
            guard let self else { return }
            self.panel = nil

            guard response == .OK, let destinationURL = panel.url else {
                completion(.failure(CocoaError(.userCancelled)))
                return
            }
            do {
                try Self.copyItem(from: sourceURL, to: destinationURL)
                completion(.success(destinationURL))
            } catch {
                completion(.failure(error))
            }
        }
    }

    // MARK: - Helpers

    /// Copies the source file byte-for-byte, replacing an existing destination
    /// (the save panel already asked the user before returning `.OK`).
    private static func copyItem(from sourceURL: URL, to destinationURL: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
    }

    /// Turns `suggestedName` (often Bing's copyright line) into a safe `.jpg`
    /// file name: strips path separators and reserved characters, removes
    /// control characters, avoids hidden files, caps the length and guarantees
    /// the `.jpg` extension.
    static func sanitizedFileName(_ suggestedName: String) -> String {
        let reserved = CharacterSet(charactersIn: "/\\:?%*|\"<>\u{0}")
        var base = suggestedName
            .components(separatedBy: reserved)
            .joined(separator: "_")
        base = base
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        // Control characters are never valid in a file name.
        base = String(base.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)

        // "Name.jpeg"/"Name.jpg" is normalized to "Name"; anything else keeps
        // its (harmless) suffix because ".jpg" is appended below.
        let nsBase = base as NSString
        let extensionName = nsBase.pathExtension.lowercased()
        if extensionName == "jpg" || extensionName == "jpeg" {
            base = nsBase.deletingPathExtension
        }

        base = base.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if base.isEmpty {
            base = "Bing Wallpaper"
        }

        // Keep the file name well below the 255-byte limit of the file systems
        // macOS supports; 200 bytes leaves room for counters and the extension.
        while base.utf8.count > 200 {
            base.removeLast()
        }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        if base.isEmpty {
            base = "Bing Wallpaper"
        }
        return base + ".jpg"
    }
}
