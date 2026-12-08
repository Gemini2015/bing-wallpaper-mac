import AppKit

/// Wires the concrete services together and owns the `AppController`.
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let paths: AppPaths
    private let startHidden: Bool
    private var controller: AppController?
    private var logger: FileLogger?

    public init(paths: AppPaths, startHidden: Bool) {
        self.paths = paths
        self.startHidden = startHidden
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let echoToStderr = ProcessInfo.processInfo.environment["BINGWALLPAPER_LOG_STDERR"] == "1"
        let logger = FileLogger.standard(paths: paths, echoToStderr: echoToStderr)
        self.logger = logger
        do {
            try paths.prepareDirectories()
        } catch {
            logger.error("Could not prepare the support directory", error: error)
        }
        NSApp.setActivationPolicy(.accessory)

        let settings = SettingsStore(paths: paths, logger: logger)
        let menu = MenuBarController(delegate: nil)
        let controller = AppController(
            provider: BingClient(logger: logger),
            store: ImageStore(paths: paths),
            wallpaper: WallpaperService(),
            settings: settings,
            loginItem: LoginItemManager(paths: paths),
            lockScreen: LockScreenService(paths: paths),
            notifier: Notifier(),
            menu: menu,
            saver: SavePanelService(),
            logger: logger,
            paths: paths
        )
        menu.delegate = controller
        self.controller = controller
        controller.start()
        logger.info("Menu bar app ready")
    }

    public func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        logger?.info("Application terminating")
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
