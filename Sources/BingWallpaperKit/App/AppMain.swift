import AppKit
import Foundation

/// Process entry point. Kept out of `main.swift` so that it can be unit tested.
public enum AppMain {
    public static func entry(arguments: [String]) -> Int32 {
        let command: CommandLineCommand
        do {
            command = try CommandLineOptions.parse(arguments)
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n\n".utf8))
            print(CommandLineOptions.helpText)
            return 64
        }

        let paths = makePaths(for: command)
        do {
            try paths.prepareDirectories()
        } catch {
            FileHandle.standardError.write(Data("warning: could not prepare \(paths.supportDirectory.path): \(error.localizedDescription)\n".utf8))
        }

        switch command {
        case .help:
            print(CommandLineOptions.helpText)
            return 0
        case .version:
            print("\(AppInfo.name) \(AppInfo.version)")
            return 0
        case .selfTest(let options):
            let logger = FileLogger(fileURL: paths.logFile, echoToStderr: true)
            return SelfTest.runBlocking(options: options, paths: paths, logger: logger)
        case .printWallpaper:
            return CLITools.printWallpaper()
        case .applyWallpaperFile(let file):
            return CLITools.applyWallpaper(path: file)
        case .printSettings:
            return CLITools.printSettings(paths: paths)
        case .setLaunchAtLogin(let enabled, _):
            return CLITools.setLaunchAtLogin(enabled: enabled, paths: paths)
        case .dumpMenu:
            return CLITools.dumpMenu(paths: paths)
        case .gui(let hidden, _):
            return runGUI(paths: paths, startHidden: hidden)
        }
    }

    private static func makePaths(for command: CommandLineCommand) -> AppPaths {
        let override: URL?
        switch command {
        case .gui(_, let directory), .printSettings(let directory), .setLaunchAtLogin(_, let directory), .dumpMenu(let directory):
            override = directory
        case .selfTest(let options):
            override = options.supportDirectory
        case .help, .version, .printWallpaper, .applyWallpaperFile:
            override = nil
        }
        return AppPaths(supportDirectory: override ?? AppPaths.defaultSupportDirectory())
    }

    private static func runGUI(paths: AppPaths, startHidden: Bool) -> Int32 {
        guard let instanceLock = SingleInstanceLock.acquire(path: paths.lockFile) else {
            FileHandle.standardError.write(Data("\(AppInfo.name) is already running.\n".utf8))
            return 0
        }

        let app = NSApplication.shared
        let delegate = AppDelegate(paths: paths, startHidden: startHidden)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)

        withExtendedLifetime(instanceLock) {
            withExtendedLifetime(delegate) {
                app.run()
            }
        }
        return 0
    }
}
