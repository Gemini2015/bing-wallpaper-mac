import AppKit
import Foundation

/// Coordinates the whole update flow: fetch Bing's image of the day, store it,
/// apply it to every display, keep the menu state and the optional lock screen
/// copy in sync.
@MainActor
public final class AppController: NSObject, MenuBarActionHandling {
    public enum Trigger: String, Sendable {
        /// First run / app launch.
        case launch
        /// Periodic change check.
        case timer
        /// "Update Now" in the menu.
        case manual
        /// The Mac woke from sleep.
        case wake
    }

    private let provider: ImageProviding
    private let store: ImageStoring
    private let wallpaperService: WallpaperApplying
    private let settingsStore: SettingsProviding
    private let loginItem: LoginItemControlling
    private let lockScreen: LockScreenSyncing
    private let notifier: Notifying
    private let menu: MenuBarControlling
    private let saver: WallpaperSaving
    private let logger: Logging
    private let paths: AppPaths
    private let pollInterval: TimeInterval
    private let timeFormatter: (Date) -> String
    private let now: () -> Date
    private let fileExists: (String) -> Bool

    private var pollTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var isUpdating = false
    /// A manual "Update Now" clicked while another update is in flight. The
    /// request is queued instead of dropped so a click can never be lost.
    private var pendingManualUpdate = false
    private var didStart = false
    private var lastErrorMessage: String?

    public init(
        provider: ImageProviding,
        store: ImageStoring,
        wallpaper: WallpaperApplying,
        settings: SettingsProviding,
        loginItem: LoginItemControlling,
        lockScreen: LockScreenSyncing,
        notifier: Notifying,
        menu: MenuBarControlling,
        saver: WallpaperSaving,
        logger: Logging,
        paths: AppPaths,
        pollInterval: TimeInterval = AppInfo.defaultPollInterval,
        timeFormatter: @escaping (Date) -> String = TimeFormatting.shortDateTime,
        now: @escaping () -> Date = Date.init,
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.provider = provider
        self.store = store
        self.wallpaperService = wallpaper
        self.settingsStore = settings
        self.loginItem = loginItem
        self.lockScreen = lockScreen
        self.notifier = notifier
        self.menu = menu
        self.saver = saver
        self.logger = logger
        self.paths = paths
        self.pollInterval = pollInterval
        self.timeFormatter = timeFormatter
        self.now = now
        self.fileExists = fileExists
        super.init()
    }

    // MARK: - Lifecycle

    public func start() {
        guard !didStart else { return }
        didStart = true
        logger.info("\(AppInfo.name) \(AppInfo.version) starting (support directory: \(paths.supportDirectory.path))")
        applyLoginItemPreference()
        refreshMenu()
        observeSystemEvents()
        schedulePolling()
        Task { await update(trigger: .launch) }
    }

    public func stop() {
        didStart = false
        pollTimer?.invalidate()
        pollTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        logger.info("\(AppInfo.name) stopped")
    }

    // MARK: - Update flow

    /// Fetches the image of the day and applies it. A manual trigger (.manual)
    /// never uses the "same image is already active" shortcut: it always asks
    /// Bing again and downloads and applies the image, regardless of when the
    /// previous update happened.
    ///
    /// Exposed for tests; the menu, timer and launch paths all funnel through it.
    public func update(trigger: Trigger) async {
        guard !isUpdating else {
            if trigger == .manual {
                // The menu disables "Update Now" while an update runs, but a
                // click can still race with a launch/timer/wake update. Queue
                // it so the explicit request is never silently dropped.
                pendingManualUpdate = true
                logger.info("Update Now requested while an update is in progress; queued")
            } else {
                logger.debug("Ignoring \(trigger.rawValue) update: another update is in progress")
            }
            return
        }
        isUpdating = true
        lastErrorMessage = nil
        refreshMenu()
        defer {
            isUpdating = false
            refreshMenu()
            if pendingManualUpdate {
                pendingManualUpdate = false
                Task { [weak self] in await self?.update(trigger: .manual) }
            }
        }

        let settings = settingsStore.settings
        let market = BingMarket.resolve(settings.market)
        let resolution = ImageResolution.resolve(settings.resolution, screenPixelWidth: widestScreenPixelWidth())
        logger.info("Updating wallpaper (trigger: \(trigger.rawValue), market: \(market), resolution: \(resolution.rawValue))")

        do {
            let image = try await provider.fetchLatestImage(market: market, resolution: resolution)

            if trigger != .manual,
               image.dayKey == settings.lastImageDayKey,
               let savedPath = settings.lastSavedWallpaperPath,
               fileExists(savedPath) {
                if isSavedWallpaperActive(savedPath) {
                    logger.info("Wallpaper is already up to date for \(image.dayKey)")
                    return
                }
                // Same image of the day, but the desktop picture was changed by
                // something else (another app or the user): re-apply the cached
                // file instead of downloading several megabytes again.
                do {
                    let result = try wallpaperService.applyAllScreens(imageURL: URL(fileURLWithPath: savedPath))
                    logger.info("Re-applied cached wallpaper for \(image.dayKey) (verified: \(result.verified))")
                    return
                } catch {
                    logger.warn("Could not re-apply the cached wallpaper, downloading it again: \(error.localizedDescription)")
                }
            }

            let data = try await provider.downloadImageData(for: image)
            guard ImageDataValidator.isValidWallpaper(data) else {
                throw BingError.unsupportedImage("downloaded data is not a usable JPEG (\(data.count) bytes)")
            }
            let fileURL = try store.saveImageData(data, for: image)
            store.pruneSavedImages(keeping: fileURL, maximumCount: AppInfo.wallpaperCacheLimit)

            let result = try wallpaperService.applyAllScreens(imageURL: fileURL)
            logger.info("Applied \(fileURL.lastPathComponent) on \(result.screenCount) display(s), verified: \(result.verified)")

            settingsStore.update { settings in
                settings.lastImageDayKey = image.dayKey
                settings.lastImageURL = image.url.absoluteString
                settings.lastImageTitle = image.title
                settings.lastCopyright = image.copyright
                settings.lastCopyrightLink = image.copyrightLink?.absoluteString
                settings.lastUpdated = self.now()
                settings.lastSavedWallpaperPath = fileURL.path
            }

            if settings.syncLockScreen {
                let outcome = await lockScreen.sync(imageData: data, image: image)
                settingsStore.update { $0.lastLockScreenOutcome = outcome.summary }
                logger.info("Lock screen sync: \(outcome.summary)")
            }

            notifier.show(.success, title: "Wallpaper updated", message: image.title.isEmpty ? image.copyright : image.title)
        } catch {
            let message = friendlyMessage(for: error)
            lastErrorMessage = message
            logger.error("Wallpaper update failed (\(trigger.rawValue)): \(message)")
            notifier.show(.failure, title: "Could not update wallpaper", message: message)
        }
    }

    /// Re-applies the current wallpaper, e.g. after a display was connected.
    public func reapplyCurrentWallpaper() {
        guard let savedPath = settingsStore.settings.lastSavedWallpaperPath, fileExists(savedPath) else { return }
        do {
            let result = try wallpaperService.applyAllScreens(imageURL: URL(fileURLWithPath: savedPath))
            logger.info("Re-applied wallpaper after display change on \(result.screenCount) display(s)")
        } catch {
            logger.error("Could not re-apply wallpaper after display change", error: error)
        }
        refreshMenu()
    }

    // MARK: - Menu state

    public func currentMenuState() -> MenuState {
        let settings = settingsStore.settings
        var state = MenuState(
            copyright: settings.lastCopyright,
            copyrightLink: settings.lastCopyrightLink.flatMap(URL.init(string:)),
            imageTitle: settings.lastImageTitle,
            dayKey: settings.lastImageDayKey,
            lastUpdated: settings.lastUpdated,
            lastUpdatedText: settings.lastUpdated.map(timeFormatter),
            launchAtLogin: settings.launchAtLogin,
            syncLockScreen: settings.syncLockScreen,
            hasCurrentWallpaper: settings.lastSavedWallpaperPath.map(fileExists) ?? false,
            isUpdating: isUpdating
        )
        if let lastErrorMessage {
            state.statusMessage = "⚠︎ \(lastErrorMessage)"
        }
        return state
    }

    public func refreshMenu() {
        menu.update(currentMenuState())
    }

    // MARK: - MenuBarActionHandling

    public func menuDidRequestUpdate() {
        Task { await update(trigger: .manual) }
    }

    public func menuDidRequestSaveWallpaper() {
        guard let savedPath = settingsStore.settings.lastSavedWallpaperPath, fileExists(savedPath) else {
            notifier.show(.failure, title: "Nothing to save", message: "No wallpaper has been downloaded yet.")
            return
        }
        let suggestedName = currentImage().suggestedFileName()
        let source = URL(fileURLWithPath: savedPath)
        logger.info("Saving wallpaper to a user selected location (suggested name: \(suggestedName))")
        saver.saveWallpaper(from: source, suggestedName: suggestedName) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let destination):
                self.logger.info("Wallpaper saved to \(destination.path)")
                self.notifier.show(.success, title: "Wallpaper saved", message: destination.lastPathComponent)
                NSWorkspace.shared.open(destination)
            case .failure(let error):
                let code = (error as NSError).code
                guard code != NSUserCancelledError else { return }
                self.logger.error("Could not save wallpaper", error: error)
                self.notifier.show(.failure, title: "Could not save wallpaper", message: error.localizedDescription)
            }
        }
    }

    public func menuDidRequestOpenCopyrightLink() {
        guard let link = settingsStore.settings.lastCopyrightLink.flatMap(URL.init(string:)) else {
            notifier.show(.info, title: "No source link", message: "The wallpaper source link is not available yet.")
            return
        }
        logger.info("Opening wallpaper source link: \(link.absoluteString)")
        NSWorkspace.shared.open(link)
    }

    public func menuDidSetLaunchAtLogin(_ enabled: Bool) {
        settingsStore.update { $0.launchAtLogin = enabled }
        do {
            try loginItem.setEnabled(enabled)
            logger.info("Launch at login \(enabled ? "enabled" : "disabled")")
            refreshMenu()
        } catch {
            // Keep the checkbox honest if the LaunchAgent could not be written.
            settingsStore.update { $0.launchAtLogin = !enabled }
            logger.error("Could not update launch at login", error: error)
            notifier.show(.failure, title: "Could not change Launch at Login", message: error.localizedDescription)
            refreshMenu()
        }
    }

    public func menuDidSetSyncLockScreen(_ enabled: Bool) {
        settingsStore.update { $0.syncLockScreen = enabled }
        refreshMenu()
        guard enabled else {
            logger.info("Lock screen sync disabled")
            return
        }
        Task { await syncLockScreenUsingSavedImage() }
    }

    public func menuDidRequestQuit() {
        logger.info("Quit requested from the menu")
        NSApp.terminate(nil)
    }

    // MARK: - Lock screen

    private func syncLockScreenUsingSavedImage() async {
        let settings = settingsStore.settings
        guard let savedPath = settings.lastSavedWallpaperPath, fileExists(savedPath) else {
            notifier.show(.info, title: "Lock screen sync", message: "Update the wallpaper once before enabling lock screen sync.")
            return
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: savedPath)) else {
            notifier.show(.failure, title: "Lock screen sync", message: "Could not read the saved wallpaper.")
            return
        }
        let outcome = await lockScreen.sync(imageData: data, image: currentImage())
        settingsStore.update { $0.lastLockScreenOutcome = outcome.summary }
        logger.info("Lock screen sync: \(outcome.summary)")
        notifier.show(outcome.isSuccess ? .success : .failure, title: "Lock screen sync", message: outcome.summary)
    }

    // MARK: - Private helpers

    private func currentImage() -> BingImage {
        let settings = settingsStore.settings
        let url = settings.lastImageURL.flatMap(URL.init(string:)) ?? URL(string: "https://www.bing.com")!
        return BingImage(
            url: url,
            urlBase: "",
            copyright: settings.lastCopyright ?? "Bing Wallpaper",
            copyrightLink: settings.lastCopyrightLink.flatMap(URL.init(string:)),
            title: settings.lastImageTitle ?? "",
            startDate: settings.lastImageDayKey ?? ""
        )
    }

    private func friendlyMessage(for error: Error) -> String {
        if let bingError = error as? BingError, let description = bingError.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    private func isSavedWallpaperActive(_ savedPath: String) -> Bool {
        let target = URL(fileURLWithPath: savedPath).standardizedFileURL.path
        return wallpaperService.currentWallpaperPaths().contains {
            URL(fileURLWithPath: $0).standardizedFileURL.path == target
        }
    }

    private func widestScreenPixelWidth() -> Int {
        let widths = NSScreen.screens.map { Int(($0.frame.width * $0.backingScaleFactor).rounded()) }
        return widths.max() ?? 1920
    }

    private func applyLoginItemPreference() {
        let desired = settingsStore.settings.launchAtLogin
        do {
            try loginItem.setEnabled(desired)
        } catch {
            logger.error("Could not apply launch at login preference", error: error)
        }
    }

    private func schedulePolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.update(trigger: .timer)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        logger.debug("Scheduled background check every \(Int(pollInterval)) second(s)")
    }

    private func observeSystemEvents() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.update(trigger: .wake)
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reapplyCurrentWallpaper()
            }
        }
    }
}

// MARK: - Formatting

public enum TimeFormatting {
    /// "8 Dec 2026 at 22:41" style short date and time.
    public static func shortDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
