import AppKit
import Foundation

/// Small JSON-oriented commands used by the smoke tests and for troubleshooting.
public enum CLITools {
    public static func printWallpaper() -> Int32 {
        let paths = WallpaperService().currentWallpaperPaths()
        let payload: [String: Any] = ["ok": true, "screens": paths]
        return printJSON(payload)
    }

    public static func applyWallpaper(path: String) -> Int32 {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return printJSON(["ok": false, "stage": "apply", "error": "File not found: \(url.path)"], exitCode: 2)
        }
        do {
            let result = try WallpaperService().applyAllScreens(imageURL: url)
            return printJSON([
                "ok": true,
                "file": url.path,
                "screens": result.screenCount,
                "verified": result.verified,
                "appliedPaths": result.appliedPaths
            ])
        } catch {
            return printJSON(["ok": false, "stage": "apply", "error": error.localizedDescription], exitCode: 2)
        }
    }

    public static func printSettings(paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        let settings = store.settings
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(settings), let json = try? JSONSerialization.jsonObject(with: data) else {
            return printJSON(["ok": false, "stage": "settings", "error": "could not encode settings"], exitCode: 2)
        }
        return printJSON(["ok": true, "settingsFile": paths.settingsFile.path, "settings": json])
    }

    /// Dumps the *real* NSMenu built by `MenuBarController` (headless: no run loop).
    @MainActor
    public static func dumpStatusMenu(paths: AppPaths) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let store = SettingsStore(paths: paths)
        let controller = MenuBarController(delegate: nil)
        controller.update(menuState(from: store))
        print(controller.debugMenuDescription())
        return 0
    }

    public static func dumpMenu(paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        print(MenuBuilder.describe(MenuBuilder.items(for: menuState(from: store))))
        return 0
    }

    private static func menuState(from store: SettingsProviding) -> MenuState {
        let settings = store.settings
        return MenuState(
            copyright: settings.lastCopyright,
            copyrightLink: settings.lastCopyrightLink.flatMap(URL.init(string:)),
            imageTitle: settings.lastImageTitle,
            dayKey: settings.lastImageDayKey,
            lastUpdated: settings.lastUpdated,
            lastUpdatedText: settings.lastUpdated.map(TimeFormatting.shortDateTime),
            launchAtLogin: settings.launchAtLogin,
            syncLockScreen: settings.syncLockScreen,
            hasCurrentWallpaper: settings.lastSavedWallpaperPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        )
    }

    public static func setMarket(code: String, paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        store.update { $0.market = code }
        return printJSON(["ok": true, "market": code, "resolvedMarket": BingMarket.resolve(code)])
    }

    public static func setResolution(_ resolution: ImageResolution, paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        store.update { $0.resolution = resolution }
        return printJSON(["ok": true, "resolution": resolution.rawValue])
    }

    public static func setLaunchAtLogin(enabled: Bool, paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        let manager = LoginItemManager(paths: paths)
        do {
            try manager.setEnabled(enabled)
        } catch {
            return printJSON(["ok": false, "stage": "launch-agent", "error": error.localizedDescription], exitCode: 2)
        }
        store.update { $0.launchAtLogin = enabled }
        return printJSON([
            "ok": true,
            "enabled": enabled,
            "launchAgent": paths.launchAgentFile.path,
            "exists": FileManager.default.fileExists(atPath: paths.launchAgentFile.path)
        ])
    }

    private static func printJSON(_ payload: [String: Any], exitCode: Int32 = 0) -> Int32 {
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let line = String(data: data, encoding: .utf8) {
            print(line)
        } else {
            print("{\"ok\":false,\"error\":\"could not encode result\"}")
            return 2
        }
        return exitCode
    }
}
