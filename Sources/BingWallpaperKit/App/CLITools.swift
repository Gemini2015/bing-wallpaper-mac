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

    public static func dumpMenu(paths: AppPaths) -> Int32 {
        let store = SettingsStore(paths: paths)
        let state = MenuState(
            copyright: store.settings.lastCopyright,
            copyrightLink: store.settings.lastCopyrightLink.flatMap(URL.init(string:)),
            imageTitle: store.settings.lastImageTitle,
            dayKey: store.settings.lastImageDayKey,
            lastUpdated: store.settings.lastUpdated,
            launchAtLogin: store.settings.launchAtLogin,
            syncLockScreen: store.settings.syncLockScreen,
            hasCurrentWallpaper: store.settings.lastSavedWallpaperPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        )
        print(MenuBuilder.describe(MenuBuilder.items(for: state)))
        return 0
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
