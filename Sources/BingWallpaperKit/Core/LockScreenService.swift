import Foundation

// OWNER: settings-startup task.

/// Keeps the lock screen in sync with the desktop wallpaper.
///
/// macOS has no public API for a *separate* lock screen image: the lock screen
/// shows the desktop picture (Apple support: "Change the wallpaper on your
/// Mac", support.apple.com/guide/mac-help/change-the-wallpaper-mchlp1904/mac).
/// So the Windows feature ("also set this image as the lock screen") has no
/// macOS equivalent to call; there is nothing to set once the desktop
/// wallpaper has been applied.
///
/// This service implements the honest equivalent: after a successful desktop
/// apply it stores the JPEG in the app's own support directory as
/// `lock-screen/current.jpg`. That keeps the image the menu bar app advertises
/// as "in sync" reproducible/inspectable (and lets "Save Wallpaper" style flows
/// or a future screensaver integration reuse it) without pretending to control
/// the lock screen.
///
/// Deliberately out of scope: the login window (the pre-login background, not
/// the lock screen after login). Apple renders it from a root-owned cache
/// (`/Library/Caches/com.apple.desktop.admin.png` / the loginwindow caches).
/// Writing it requires root, the on-disk format is undocumented, it is
/// unreliable on current macOS releases (26/27), and with FileVault enabled the
/// pre-boot login UI uses the system wallpaper regardless. This app never
/// escalates privileges (`sudo`, `osascript` prompts), never writes to root
/// owned locations and never touches loginwindow settings.
public final class LockScreenService: LockScreenSyncing {
    public init(paths: AppPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let fileManager: FileManager

    /// File name of the single current copy (stored inside `lockScreenDirectory`).
    private static let currentImageFileName = "current.jpg"

    public func sync(imageData: Data, image: BingImage) async -> LockScreenSyncOutcome {
        guard !imageData.isEmpty else {
            return .skipped("There is no image data to mirror for the lock screen.")
        }
        guard ImageDataValidator.looksLikeJPEG(imageData) else {
            return .skipped("The image data is not a JPEG, so no lock screen copy was written.")
        }

        let directory = paths.lockScreenDirectory
        let currentURL = directory.appendingPathComponent(Self.currentImageFileName)
        do {
            // The directory normally exists (the app prepares it at startup),
            // but an isolated --support-dir or a wipe must not break this.
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            // Atomic write: never leave a truncated JPEG behind for whatever
            // consumes the copy (a screensaver, the next launch, a user).
            try imageData.write(to: currentURL, options: .atomic)
        } catch {
            return .failed("Could not write the lock screen copy: \(error.localizedDescription)")
        }

        removeStaleCopies(in: directory, keeping: currentURL)
        // The desktop wallpaper (already applied by the caller) is what the
        // lock screen shows; the copy above is just kept in sync alongside it.
        return .mirroredBySystem("Lock screen mirrors the desktop wallpaper (macOS has no separate lock screen image).")
    }

    /// Removes any wallpaper copies left behind by an earlier version or run.
    /// Best effort only: stale files are a cosmetic issue, never an error.
    private func removeStaleCopies(in directory: URL, keeping currentURL: URL) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in contents where url.lastPathComponent != currentURL.lastPathComponent {
            let isRegularFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
            guard isRegularFile else { continue }
            try? fileManager.removeItem(at: url)
        }
    }
}
