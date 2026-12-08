import Foundation
import XCTest
@testable import BingWallpaperKit

final class SettingsStoreTests: XCTestCase {
    // MARK: - Defaults

    func testMissingFileYieldsDefaultsAndMaterialisesSettingsFile() throws {
        let environment = makeTestEnvironment()
        let store = SettingsStore(paths: environment.paths)

        XCTAssertEqual(store.settings, AppSettings())
        XCTAssertEqual(store.settings.launchAtLogin, true)
        XCTAssertEqual(store.settings.syncLockScreen, true)
        XCTAssertEqual(store.settings.market, "auto")
        XCTAssertEqual(store.settings.resolution, .auto)

        // The defaults are written out so the CLI tools and users have a file
        // to inspect on a fresh install.
        XCTAssertTrue(environment.exists(environment.paths.settingsFile))
        let decoded = try decodeSettingsFile(at: environment.paths.settingsFile)
        XCTAssertEqual(decoded, AppSettings())
    }

    func testDefaultSettingsFileIsSortedAndPrettyPrintedJSON() throws {
        let environment = makeTestEnvironment()
        _ = SettingsStore(paths: environment.paths)

        let text = try String(contentsOf: environment.paths.settingsFile, encoding: .utf8)
        XCTAssertTrue(text.contains("\n"), "expected pretty printed JSON")
        XCTAssertTrue(text.contains("\"market\""))
        XCTAssertTrue(text.contains("\"launchAtLogin\""))
    }

    // MARK: - Tolerant decoding

    func testPartialJSONUsesDefaultsForMissingKeys() throws {
        let environment = makeTestEnvironment()
        try environment.write(
            Data(#"{"launchAtLogin": false, "market": "zh-CN"}"#.utf8),
            to: environment.paths.settingsFile
        )

        let settings = SettingsStore(paths: environment.paths).settings
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertEqual(settings.market, "zh-CN")
        // Missing keys fall back to the documented defaults.
        XCTAssertTrue(settings.syncLockScreen)
        XCTAssertEqual(settings.resolution, .auto)
        XCTAssertNil(settings.lastImageDayKey)
        XCTAssertNil(settings.lastUpdated)
    }

    func testUnknownKeysAreIgnored() throws {
        let environment = makeTestEnvironment()
        try environment.write(
            Data(#"{"launchAtLogin": false, "someFutureOption": {"nested": [1, 2, 3]}}"#.utf8),
            to: environment.paths.settingsFile
        )

        let settings = SettingsStore(paths: environment.paths).settings
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertTrue(settings.syncLockScreen)
    }

    func testOlderSettingsWithoutResolutionFieldDefaultToAuto() throws {
        let environment = makeTestEnvironment()
        try environment.write(
            Data(#"{"launchAtLogin": true, "syncLockScreen": false, "market": "en-US"}"#.utf8),
            to: environment.paths.settingsFile
        )

        let settings = SettingsStore(paths: environment.paths).settings
        XCTAssertEqual(settings.resolution, .auto)
        XCTAssertFalse(settings.syncLockScreen)
    }

    // MARK: - Corrupt file recovery

    func testCorruptFileIsQuarantinedAndDefaultsAreUsed() throws {
        let environment = makeTestEnvironment()
        let brokenContents = Data("}{ this is not json".utf8)
        try environment.write(brokenContents, to: environment.paths.settingsFile)

        let store = SettingsStore(paths: environment.paths)

        XCTAssertEqual(store.settings, AppSettings())
        let quarantined = environment.paths.settingsFile.appendingPathExtension("broken")
        XCTAssertTrue(environment.exists(quarantined))
        XCTAssertEqual(try Data(contentsOf: quarantined), brokenContents)
        // The store keeps working: a later update persists a fresh file.
        store.update { $0.market = "de-DE" }
        XCTAssertTrue(environment.exists(environment.paths.settingsFile))
        XCTAssertEqual(SettingsStore(paths: environment.paths).settings.market, "de-DE")
    }

    func testInvalidResolutionValueIsTreatedAsCorrupt() throws {
        let environment = makeTestEnvironment()
        try environment.write(
            Data(#"{"resolution": "ultra-hd-8k"}"#.utf8),
            to: environment.paths.settingsFile
        )

        let store = SettingsStore(paths: environment.paths)
        XCTAssertEqual(store.settings, AppSettings())
        XCTAssertTrue(environment.exists(environment.paths.settingsFile.appendingPathExtension("broken")))
    }

    func testCorruptRecoveryReplacesAnOlderBrokenFile() throws {
        let environment = makeTestEnvironment()
        let staleBroken = Data("older broken".utf8)
        try environment.write(staleBroken, to: environment.paths.settingsFile.appendingPathExtension("broken"))
        let freshBroken = Data("newer broken".utf8)
        try environment.write(freshBroken, to: environment.paths.settingsFile)

        _ = SettingsStore(paths: environment.paths)

        XCTAssertEqual(
            try Data(contentsOf: environment.paths.settingsFile.appendingPathExtension("broken")),
            freshBroken
        )
    }

    // MARK: - Persistence round trip

    func testUpdatePersistsAndAFreshStoreReadsItBack() throws {
        let environment = makeTestEnvironment()
        let store = SettingsStore(paths: environment.paths)

        store.update { settings in
            settings.launchAtLogin = false
            settings.syncLockScreen = false
            settings.market = "ja-JP"
            settings.resolution = .uhd
            settings.lastImageDayKey = "20261208"
            settings.lastImageURL = "https://www.bing.com/th?id=OHR.Test_UHD.jpg"
            settings.lastCopyright = "Test copyright"
            settings.lastCopyrightLink = "https://www.bing.com/search?q=test"
            settings.lastImageTitle = "Test title"
            settings.lastSavedWallpaperPath = "/tmp/bing-20261208.jpg"
            settings.lastLockScreenOutcome = "mirrored"
        }

        let reloaded = SettingsStore(paths: environment.paths).settings
        XCTAssertFalse(reloaded.launchAtLogin)
        XCTAssertFalse(reloaded.syncLockScreen)
        XCTAssertEqual(reloaded.market, "ja-JP")
        XCTAssertEqual(reloaded.resolution, .uhd)
        XCTAssertEqual(reloaded.lastImageDayKey, "20261208")
        XCTAssertEqual(reloaded.lastImageURL, "https://www.bing.com/th?id=OHR.Test_UHD.jpg")
        XCTAssertEqual(reloaded.lastCopyright, "Test copyright")
        XCTAssertEqual(reloaded.lastCopyrightLink, "https://www.bing.com/search?q=test")
        XCTAssertEqual(reloaded.lastImageTitle, "Test title")
        XCTAssertEqual(reloaded.lastSavedWallpaperPath, "/tmp/bing-20261208.jpg")
        XCTAssertEqual(reloaded.lastLockScreenOutcome, "mirrored")
    }

    func testISODateRoundTrip() throws {
        let environment = makeTestEnvironment()
        let date = Date(timeIntervalSince1970: 1_700_000_000) // whole seconds
        let store = SettingsStore(paths: environment.paths)
        store.update { settings in
            settings.lastUpdated = date
            settings.lastImageDayKey = "20261208"
        }

        // The file uses ISO 8601 so other tools can read it.
        let text = try String(contentsOf: environment.paths.settingsFile, encoding: .utf8)
        XCTAssertTrue(text.contains("2023-11-14T22:13:20Z"), "expected an ISO 8601 timestamp in:\n\(text)")

        let reloaded = SettingsStore(paths: environment.paths).settings
        XCTAssertEqual(reloaded.lastUpdated, date)
    }

    func testUpdateAndReloadPicksUpExternalChanges() throws {
        let environment = makeTestEnvironment()
        let store = SettingsStore(paths: environment.paths)
        store.update { $0.market = "zh-CN" }
        XCTAssertEqual(store.settings.market, "zh-CN")

        // Another process (e.g. `--set-market`) rewrites the file.
        let otherProcess = SettingsStore(paths: environment.paths)
        otherProcess.update { $0.market = "de-DE" }

        store.reload()
        XCTAssertEqual(store.settings.market, "de-DE")
    }

    func testUpdateReturnsTheNewSnapshot() {
        let environment = makeTestEnvironment()
        let store = SettingsStore(paths: environment.paths)

        let snapshot = store.update { $0.market = "fr-FR" }
        XCTAssertEqual(snapshot.market, "fr-FR")
        XCTAssertEqual(store.settings, snapshot)
    }

    // MARK: - Robustness

    func testUnwritableSettingsNeverPreventStartup() throws {
        let environment = makeTestEnvironment()
        // Make the support directory impossible to create: a regular file.
        try environment.write(Data("not a directory".utf8), to: environment.paths.supportDirectory)

        let store = SettingsStore(paths: environment.paths)
        XCTAssertEqual(store.settings, AppSettings())

        // The in-memory value stays authoritative even when persisting fails...
        store.update { $0.market = "zh-CN" }
        XCTAssertEqual(store.settings.market, "zh-CN")

        // ...and reloading an unreadable file falls back to defaults again.
        store.reload()
        XCTAssertEqual(store.settings.market, "auto")
    }

    func testSettingsFileIsAtomicallyRewritten() throws {
        let environment = makeTestEnvironment()
        let store = SettingsStore(paths: environment.paths)
        store.update { $0.market = "en-GB" }

        let data = try Data(contentsOf: environment.paths.settingsFile)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data))
        // No temp files were left behind next to the settings file.
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: environment.paths.supportDirectory.path),
            ["settings.json"]
        )
    }

    // MARK: - Helpers

    private func decodeSettingsFile(at url: URL) throws -> AppSettings {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppSettings.self, from: data)
    }
}
