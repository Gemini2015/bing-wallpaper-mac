import Foundation
import XCTest
@testable import BingWallpaperKit

final class ModelsTests: XCTestCase {
    // MARK: - App identity

    func testAppInfoConstantsAreStable() {
        XCTAssertEqual(AppInfo.bundleIdentifier, "com.bingwallpaper.mac")
        XCTAssertEqual(AppInfo.launchAgentLabel, "com.bingwallpaper.mac.launchagent")
        XCTAssertEqual(AppInfo.wallpaperCacheLimit, 30)
        XCTAssertEqual(AppInfo.defaultPollInterval, 60 * 60)
        XCTAssertFalse(AppInfo.name.isEmpty)
        XCTAssertFalse(AppInfo.version.isEmpty)
    }

    // MARK: - BingImage

    func testDayKeyIsTheStartDate() {
        XCTAssertEqual(makeTestImage(dayKey: "20261208").dayKey, "20261208")
    }

    func testSuggestedFileNameSanitizesReservedCharacters() {
        let name = makeTestImage(copyright: "Snow / forest \\ lake: 2026? 100% *star* | \"quoted\" <tag>")
            .suggestedFileName()

        XCTAssertFalse(name.isEmpty)
        for reserved in ["/", "\\", ":", "?", "%", "*", "|", "\"", "<", ">"] {
            XCTAssertFalse(name.contains(reserved), "file name still contains \(reserved): \(name)")
        }
    }

    func testSuggestedFileNameTrimsWhitespaceAndLeadingDots() {
        XCTAssertEqual(makeTestImage(copyright: "  ...  ").suggestedFileName(), "Bing Wallpaper")
        XCTAssertEqual(makeTestImage(copyright: "").suggestedFileName(), "Bing Wallpaper")
        XCTAssertEqual(makeTestImage(copyright: "Normal credit (© Someone)").suggestedFileName(), "Normal credit (© Someone)")
    }

    func testSuggestedFileNameIsCappedAt120Characters() {
        let name = makeTestImage(copyright: String(repeating: "a", count: 500)).suggestedFileName()
        XCTAssertEqual(name.count, 120)
    }

    // MARK: - Resolution

    func testAutoResolutionPicksUHDForWideDisplays() {
        XCTAssertEqual(ImageResolution.resolve(.auto, screenPixelWidth: 5120), .uhd)
        XCTAssertEqual(ImageResolution.resolve(.auto, screenPixelWidth: 3840), .uhd)
        XCTAssertEqual(ImageResolution.resolve(.auto, screenPixelWidth: 3200), .uhd)
        XCTAssertEqual(ImageResolution.resolve(.auto, screenPixelWidth: 3199), .fullHD)
        XCTAssertEqual(ImageResolution.resolve(.auto, screenPixelWidth: 1920), .fullHD)
    }

    func testExplicitResolutionIsNeverOverridden() {
        XCTAssertEqual(ImageResolution.resolve(.uhd, screenPixelWidth: 1024), .uhd)
        XCTAssertEqual(ImageResolution.resolve(.fullHD, screenPixelWidth: 5120), .fullHD)
    }

    func testResolutionRawValuesAndSuffixes() {
        XCTAssertEqual(ImageResolution.auto.rawValue, "auto")
        XCTAssertEqual(ImageResolution.uhd.rawValue, "uhd")
        XCTAssertEqual(ImageResolution.fullHD.rawValue, "full-hd")
        XCTAssertNil(ImageResolution.auto.urlSuffix)
        XCTAssertEqual(ImageResolution.uhd.urlSuffix, "_UHD")
        XCTAssertEqual(ImageResolution.fullHD.urlSuffix, "_1920x1080")
        XCTAssertEqual(ImageResolution.allCases.count, 3)
    }

    // MARK: - Market

    func testExplicitMarketIsPassedThrough() {
        XCTAssertEqual(BingMarket.resolve("zh-CN"), "zh-CN")
        XCTAssertEqual(BingMarket.resolve("  en-GB  "), "en-GB")
        XCTAssertEqual(BingMarket.resolve("de-DE", locale: Locale(identifier: "en_US")), "de-DE")
    }

    func testAutoMarketUsesTheLocale() {
        XCTAssertEqual(BingMarket.resolve("auto", locale: Locale(identifier: "en_US")), "en-US")
        XCTAssertEqual(BingMarket.resolve("", locale: Locale(identifier: "zh_CN")), "zh-CN")
        XCTAssertEqual(BingMarket.resolve("AUTO", locale: Locale(identifier: "ja_JP")), "ja-JP")
    }

    func testFallbackMarketIsEnglishUS() {
        XCTAssertEqual(BingMarket.fallback, "en-US")
    }

    // MARK: - Image data validation

    func testLooksLikeJPEG() {
        XCTAssertTrue(ImageDataValidator.looksLikeJPEG(Data([0xFF, 0xD8, 0xFF])))
        XCTAssertTrue(ImageDataValidator.looksLikeJPEG(TestData.jpegPayload(byteCount: 10)))
        XCTAssertFalse(ImageDataValidator.looksLikeJPEG(Data([0x89, 0x50, 0x4E, 0x47])))
        XCTAssertFalse(ImageDataValidator.looksLikeJPEG(Data()))
        XCTAssertFalse(ImageDataValidator.looksLikeJPEG(Data([0xFF, 0xD8])))
    }

    func testValidWallpaperRequiresJPEGAndReasonableSize() {
        XCTAssertTrue(ImageDataValidator.isValidWallpaper(TestData.jpegPayload()))
        XCTAssertTrue(
            ImageDataValidator.isValidWallpaper(
                TestData.jpegPayload(byteCount: ImageDataValidator.minimumReasonableSize)
            )
        )
        XCTAssertFalse(
            ImageDataValidator.isValidWallpaper(
                TestData.jpegPayload(byteCount: ImageDataValidator.minimumReasonableSize - 1)
            )
        )
        XCTAssertFalse(ImageDataValidator.isValidWallpaper(TestData.tinyJPEG))
        XCTAssertFalse(ImageDataValidator.isValidWallpaper(TestData.notJPEG))
    }

    // MARK: - Lock screen outcome

    func testLockScreenOutcomeSummaryAndSuccess() {
        XCTAssertEqual(LockScreenSyncOutcome.mirroredBySystem("mirrored").summary, "mirrored")
        XCTAssertEqual(LockScreenSyncOutcome.skipped("skipped reason").summary, "skipped reason")
        XCTAssertEqual(LockScreenSyncOutcome.failed("failure reason").summary, "failure reason")

        XCTAssertTrue(LockScreenSyncOutcome.mirroredBySystem("x").isSuccess)
        XCTAssertTrue(LockScreenSyncOutcome.skipped("x").isSuccess)
        XCTAssertFalse(LockScreenSyncOutcome.failed("x").isSuccess)
    }

    // MARK: - Errors

    func testBingErrorDescriptions() {
        XCTAssertEqual(BingError.badStatus(404).errorDescription, "Bing returned HTTP 404.")
        XCTAssertEqual(BingError.noImages.errorDescription, "Bing did not return an image of the day.")
        XCTAssertEqual(BingError.emptyImageData.errorDescription, "Bing returned an empty image.")
        XCTAssertEqual(
            BingError.unexpectedContentType("text/html").errorDescription,
            "Bing returned an unexpected content type: text/html"
        )
        XCTAssertEqual(BingError.invalidURL("x").errorDescription, "Invalid Bing URL: x")
        for error in [
            BingError.malformedPayload("why"),
            BingError.transport("why"),
            BingError.unsupportedImage("why")
        ] {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }

    func testWallpaperErrorDescriptions() {
        XCTAssertFalse((WallpaperError.imageNotFound("/tmp/x").errorDescription ?? "").isEmpty)
        XCTAssertFalse((WallpaperError.imageNotReadable("/tmp/x").errorDescription ?? "").isEmpty)
        XCTAssertFalse((WallpaperError.noDisplays.errorDescription ?? "").isEmpty)
    }

    // MARK: - Defaults

    func testAppSettingsDefaults() {
        let settings = AppSettings()
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertTrue(settings.syncLockScreen)
        XCTAssertEqual(settings.market, "auto")
        XCTAssertEqual(settings.resolution, .auto)
        XCTAssertNil(settings.lastImageDayKey)
        XCTAssertNil(settings.lastUpdated)
        XCTAssertNil(settings.lastSavedWallpaperPath)
        XCTAssertNil(settings.lastLockScreenOutcome)
    }

    func testMenuStateDefaults() {
        let state = MenuState()
        XCTAssertNil(state.copyright)
        XCTAssertNil(state.copyrightLink)
        XCTAssertNil(state.imageTitle)
        XCTAssertNil(state.dayKey)
        XCTAssertNil(state.lastUpdated)
        XCTAssertNil(state.lastUpdatedText)
        XCTAssertTrue(state.launchAtLogin)
        XCTAssertTrue(state.syncLockScreen)
        XCTAssertFalse(state.hasCurrentWallpaper)
        XCTAssertFalse(state.isUpdating)
        XCTAssertNil(state.statusMessage)
        XCTAssertEqual(state.version, AppInfo.version)
    }

    // MARK: - AppPaths

    func testAppPathsLayoutIsDerivedFromTheSupportDirectory() {
        let support = URL(fileURLWithPath: "/tmp/support", isDirectory: true)
        let launchAgents = URL(fileURLWithPath: "/tmp/LaunchAgents", isDirectory: true)
        let paths = AppPaths(supportDirectory: support, launchAgentsDirectory: launchAgents)

        XCTAssertEqual(paths.settingsFile, support.appendingPathComponent("settings.json"))
        XCTAssertEqual(paths.wallpapersDirectory, support.appendingPathComponent("wallpapers", isDirectory: true))
        XCTAssertEqual(paths.lockScreenDirectory, support.appendingPathComponent("lock-screen", isDirectory: true))
        XCTAssertEqual(paths.logsDirectory, support.appendingPathComponent("logs", isDirectory: true))
        XCTAssertEqual(paths.logFile, support.appendingPathComponent("logs/bingwallpaper.log"))
        XCTAssertEqual(paths.lockFile, support.appendingPathComponent("instance.lock"))
        XCTAssertEqual(
            paths.launchAgentFile,
            launchAgents.appendingPathComponent("com.bingwallpaper.mac.launchagent.plist")
        )
        XCTAssertEqual(paths.path(forDayKey: "20261208").lastPathComponent, "bing-20261208.jpg")
        XCTAssertEqual(paths.path(forDayKey: "20261208").deletingLastPathComponent(), paths.wallpapersDirectory)
    }

    func testPrepareDirectoriesCreatesEveryWritableDirectory() throws {
        let environment = makeTestEnvironment()
        try environment.paths.prepareDirectories()

        for directory in [
            environment.paths.supportDirectory,
            environment.paths.wallpapersDirectory,
            environment.paths.lockScreenDirectory,
            environment.paths.logsDirectory
        ] {
            var isDirectory: ObjCBool = false
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                "missing directory \(directory.path)"
            )
            XCTAssertTrue(isDirectory.boolValue)
        }
    }

    // MARK: - Command line parsing

    func testCommandLineParsesSelfTestWithSupportDirectory() throws {
        let command = try CommandLineOptions.parse([
            "--self-test", "--apply", "--market", "zh-CN", "--resolution", "uhd",
            "--support-dir", "/tmp/bwp"
        ])
        guard case .selfTest(let options) = command else {
            return XCTFail("expected a self-test command, got \(command)")
        }
        XCTAssertTrue(options.applyWallpaper)
        XCTAssertEqual(options.market, "zh-CN")
        XCTAssertEqual(options.resolution, .uhd)
        XCTAssertEqual(options.supportDirectory?.path, "/tmp/bwp")
    }

    func testCommandLineThreadsSupportDirectoryIntoCLICommands() throws {
        let cases: [(CommandLineCommand, String)] = [
            (.dumpMenu(supportDirectory: nil), "dump-menu"),
            (.dumpStatusMenu(supportDirectory: nil), "dump-status-menu"),
            (.printSettings(supportDirectory: nil), "print-settings"),
            (.setMarket("en-US", supportDirectory: nil), "set-market"),
            (.setResolution(.fullHD, supportDirectory: nil), "set-resolution"),
            (.setLaunchAtLogin(true, supportDirectory: nil), "set-launch-at-login")
        ]
        for (command, _) in cases {
            var arguments: [String] = []
            switch command {
            case .dumpMenu: arguments = ["--dump-menu"]
            case .dumpStatusMenu: arguments = ["--dump-status-menu"]
            case .printSettings: arguments = ["--print-settings"]
            case .setMarket(let code, _): arguments = ["--set-market", code]
            case .setResolution(let resolution, _): arguments = ["--set-resolution", resolution.rawValue]
            case .setLaunchAtLogin(let enabled, _): arguments = ["--set-launch-at-login", enabled ? "true" : "false"]
            default: XCTFail("unexpected command")
            }
            arguments += ["--support-dir", "/tmp/bwp"]
            let parsed = try CommandLineOptions.parse(arguments)
            let override: URL?
            switch parsed {
            case .dumpMenu(let directory), .dumpStatusMenu(let directory), .printSettings(let directory),
                 .setMarket(_, let directory), .setResolution(_, let directory), .setLaunchAtLogin(_, let directory):
                override = directory
            default:
                override = nil
            }
            XCTAssertEqual(override?.path, "/tmp/bwp", "support dir lost for \(arguments)")
        }
    }

    func testCommandLineRejectsUnknownOptions() {
        XCTAssertThrowsError(try CommandLineOptions.parse(["--definitely-not-an-option"]))
    }

    func testCommandLineParsesVersionAndHelp() throws {
        guard case .version = try CommandLineOptions.parse(["--version"]) else {
            return XCTFail("expected --version")
        }
        guard case .help = try CommandLineOptions.parse(["-h"]) else {
            return XCTFail("expected -h")
        }
        guard case .gui(let hidden, _) = try CommandLineOptions.parse(["--hidden"]) else {
            return XCTFail("expected the GUI command")
        }
        XCTAssertTrue(hidden)
    }
}
