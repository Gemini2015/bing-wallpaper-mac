import Foundation
import XCTest
@testable import BingWallpaperKit

/// End-to-end tests of the update flow with fake services and a temporary
/// support directory (real `SettingsStore`/`ImageStore`, no network, no
/// `~/Library` writes).
final class AppControllerTests: XCTestCase {
    // MARK: - First run

    @MainActor
    func testFirstRunFetchesDownloadsAppliesAndPersistsSettings() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        let expectedFile = environment.paths.path(forDayKey: "20261208")

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.provider.fetchCallCount, 1)
        XCTAssertEqual(harness.provider.requestedResolutions.count, 1)
        XCTAssertEqual(harness.provider.downloadCallCount, 1)
        XCTAssertEqual(harness.provider.downloadedImages, [harness.provider.image])
        XCTAssertEqual(harness.wallpaper.appliedURLs, [expectedFile])
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedFile.path))
        XCTAssertEqual(try Data(contentsOf: expectedFile), harness.provider.imageData)

        // The day, credit and file are persisted for the next launch/menu.
        let persisted = SettingsStore(paths: environment.paths).settings
        XCTAssertEqual(persisted.lastImageDayKey, "20261208")
        XCTAssertEqual(persisted.lastImageURL, harness.provider.image.url.absoluteString)
        XCTAssertEqual(persisted.lastImageTitle, "Test title")
        XCTAssertEqual(persisted.lastCopyright, "Test copyright (© Test)")
        XCTAssertEqual(persisted.lastCopyrightLink, harness.provider.image.copyrightLink?.absoluteString)
        XCTAssertEqual(persisted.lastUpdated, harness.fixedNow)
        XCTAssertEqual(persisted.lastSavedWallpaperPath, expectedFile.path)

        // Lock screen sync is on by default and is fed the downloaded bytes.
        XCTAssertEqual(harness.lockScreen.syncCallCount, 1)
        XCTAssertEqual(harness.lockScreen.lastImageData, harness.provider.imageData)
        XCTAssertEqual(harness.lockScreen.lastImage, harness.provider.image)
        XCTAssertEqual(persisted.lastLockScreenOutcome, harness.lockScreen.outcome.summary)

        // One success notice; the menu ends in a usable, up-to-date state.
        XCTAssertTrue(harness.notifier.failures.isEmpty)
        XCTAssertEqual(harness.notifier.successes.count, 1)
        XCTAssertEqual(harness.notifier.successes.first?.title, "Wallpaper updated")
        XCTAssertEqual(harness.notifier.successes.first?.message, "Test title")

        let state = try XCTUnwrap(harness.menu.lastState)
        XCTAssertFalse(state.isUpdating)
        XCTAssertTrue(state.hasCurrentWallpaper)
        XCTAssertEqual(state.dayKey, "20261208")
        XCTAssertEqual(state.copyright, "Test copyright (© Test)")
        XCTAssertEqual(state.imageTitle, "Test title")
        XCTAssertEqual(state.lastUpdatedText, "fixed")
        XCTAssertNil(state.statusMessage)
    }

    @MainActor
    func testSuccessNoticeFallsBackToCopyrightWhenTheTitleIsEmpty() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.provider.image = makeTestImage(copyright: "Only a credit", title: "")

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.notifier.successes.first?.message, "Only a credit")
    }

    // MARK: - Unchanged day

    @MainActor
    func testUnchangedDaySkipsDownloadWhenTheCachedWallpaperIsActive() async throws {
        for trigger in [AppController.Trigger.launch, .timer, .wake] {
            let environment = makeTestEnvironment()
            let savedURL = environment.paths.path(forDayKey: "20261208")
            try environment.write(TestData.jpegPayload(), to: savedURL)
            let harness = makeHarness(environment: environment) { store in
                store.update {
                    $0.lastImageDayKey = "20261208"
                    $0.lastSavedWallpaperPath = savedURL.path
                }
            }
            harness.wallpaper.currentPaths = [savedURL.path]

            await harness.controller.update(trigger: trigger)

            XCTAssertEqual(harness.provider.fetchCallCount, 1, "\(trigger.rawValue) should still ask Bing")
            XCTAssertEqual(harness.provider.downloadCallCount, 0, "\(trigger.rawValue) must not download again")
            XCTAssertTrue(harness.wallpaper.appliedURLs.isEmpty, "\(trigger.rawValue) must not re-apply an active wallpaper")
            XCTAssertTrue(harness.notifier.notices.isEmpty)
        }
    }

    @MainActor
    func testUnchangedDayReAppliesCachedWallpaperWhenItIsNotActive() async throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.lastImageDayKey = "20261208"
                $0.lastSavedWallpaperPath = savedURL.path
            }
        }
        harness.wallpaper.currentPaths = [] // someone else changed the desktop picture

        await harness.controller.update(trigger: .timer)

        XCTAssertEqual(harness.provider.downloadCallCount, 0, "the cached file is reused instead of re-downloading")
        XCTAssertEqual(harness.wallpaper.appliedURLs, [savedURL])
        XCTAssertTrue(harness.notifier.notices.isEmpty)
    }

    @MainActor
    func testUnchangedDayFallsBackToDownloadWhenTheReApplyFails() async throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.lastImageDayKey = "20261208"
                $0.lastSavedWallpaperPath = savedURL.path
            }
        }
        harness.wallpaper.currentPaths = []
        harness.wallpaper.errorsByCall[1] = WallpaperError.imageNotFound(savedURL.path)

        await harness.controller.update(trigger: .timer)

        XCTAssertEqual(harness.provider.downloadCallCount, 1, "a failed re-apply must fall through to a fresh download")
        XCTAssertEqual(harness.wallpaper.appliedURLs.count, 2)
        XCTAssertEqual(harness.wallpaper.appliedURLs.first, savedURL)
        XCTAssertEqual(harness.wallpaper.appliedURLs.last, environment.paths.path(forDayKey: "20261208"))
        XCTAssertEqual(harness.notifier.successes.count, 1)
    }

    @MainActor
    func testManualTriggerAlwaysDownloadsEvenWhenTheDayIsUnchanged() async throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.lastImageDayKey = "20261208"
                $0.lastSavedWallpaperPath = savedURL.path
            }
        }
        harness.wallpaper.currentPaths = [savedURL.path]

        await harness.controller.update(trigger: .manual)

        XCTAssertEqual(harness.provider.fetchCallCount, 1, "Update Now must ask Bing again")
        XCTAssertEqual(harness.provider.downloadCallCount, 1, "Update Now must download again")
        XCTAssertEqual(harness.wallpaper.appliedURLs.count, 1)
        XCTAssertEqual(harness.notifier.successes.count, 1)
    }

    @MainActor
    func testManualUpdateRequestedWhileAnotherUpdateRunsIsQueued() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        let gate = TestGate()
        harness.provider.gate = gate

        let firstUpdate = Task { await harness.controller.update(trigger: .timer) }
        await waitUntil("the timer update starts") { harness.provider.fetchCallCount == 1 }

        // Clicking "Update Now" while the timer update is suspended must not be
        // silently discarded: it is queued and runs after the current update.
        await harness.controller.update(trigger: .manual)
        XCTAssertEqual(
            harness.provider.fetchCallCount,
            1,
            "the queued manual fetch must wait for the running update"
        )

        await gate.open()
        await firstUpdate.value
        await waitUntil("the queued manual update starts") { harness.provider.fetchCallCount == 2 }

        XCTAssertEqual(harness.provider.fetchCallCount, 2)
        XCTAssertEqual(harness.provider.downloadCallCount, 2)
        XCTAssertEqual(harness.notifier.successes.count, 2)
    }

    @MainActor
    func testUpdateNowMenuActionAlwaysFetchesEvenWhenTheImageIsAlreadyActive() async throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.lastImageDayKey = "20261208"
                $0.lastSavedWallpaperPath = savedURL.path
            }
        }
        harness.wallpaper.currentPaths = [savedURL.path]

        // Exercise the real menu entry point, not just AppController.update().
        harness.controller.menuDidRequestUpdate()
        await waitUntil("the menu action downloads a fresh image") {
            harness.provider.downloadCallCount == 1
        }

        XCTAssertEqual(harness.provider.fetchCallCount, 1, "Update Now must ask Bing again")
        XCTAssertEqual(harness.provider.downloadCallCount, 1, "Update Now must download again")
        XCTAssertEqual(harness.wallpaper.appliedURLs, [savedURL])
        XCTAssertEqual(harness.notifier.successes.count, 1)
    }

    // MARK: - Failures keep the menu usable

    @MainActor
    func testDownloadFailureShowsFailureNoticeAndLeavesTheMenuUsable() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.provider.downloadError = BingError.transport("offline")

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.notifier.failures.count, 1)
        XCTAssertEqual(harness.notifier.failures.first?.title, "Could not update wallpaper")
        XCTAssertEqual(harness.notifier.failures.first?.message, "Network error: offline")
        XCTAssertTrue(harness.wallpaper.appliedURLs.isEmpty)

        // Nothing was persisted as the current wallpaper.
        let persisted = SettingsStore(paths: environment.paths).settings
        XCTAssertNil(persisted.lastImageDayKey)
        XCTAssertNil(persisted.lastSavedWallpaperPath)

        // The menu shows the error but stays usable.
        let state = try XCTUnwrap(harness.menu.lastState)
        XCTAssertFalse(state.isUpdating)
        XCTAssertEqual(state.statusMessage, "⚠︎ Network error: offline")
        let items = MenuBuilder.items(for: state)
        let updateItem = try XCTUnwrap(items.first { $0.kind == .action(.update) })
        XCTAssertEqual(updateItem.title, "Update Now")
        XCTAssertTrue(updateItem.isEnabled)
        let saveItem = try XCTUnwrap(items.first { $0.kind == .action(.saveWallpaper) })
        XCTAssertFalse(saveItem.isEnabled)
    }

    @MainActor
    func testFetchFailureIsShownWithBingErrorDescription() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.provider.fetchError = BingError.badStatus(503)

        await harness.controller.update(trigger: .timer)

        XCTAssertEqual(harness.notifier.failures.first?.message, "Bing returned HTTP 503.")
        XCTAssertEqual(harness.provider.downloadCallCount, 0)
    }

    @MainActor
    func testInvalidDownloadedImageIsRejectedBeforeSaving() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.provider.imageData = TestData.tinyJPEG

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.notifier.failures.count, 1)
        XCTAssertTrue(harness.wallpaper.appliedURLs.isEmpty)
        XCTAssertEqual(relativeFilePaths(in: environment.paths.wallpapersDirectory), [])
    }

    @MainActor
    func testStatusMessageIsClearedAfterASuccessfulRetry() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.provider.downloadError = BingError.transport("offline")

        await harness.controller.update(trigger: .launch)
        XCTAssertNotNil(harness.menu.lastState?.statusMessage)

        harness.provider.downloadError = nil
        await harness.controller.update(trigger: .manual)

        let state = try XCTUnwrap(harness.menu.lastState)
        XCTAssertNil(state.statusMessage)
        XCTAssertEqual(harness.notifier.successes.count, 1)
    }

    // MARK: - Lock screen

    @MainActor
    func testLockScreenSyncUsesDownloadedImageData() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.lockScreen.syncCallCount, 1)
        XCTAssertEqual(harness.lockScreen.lastImageData, harness.provider.imageData)
        XCTAssertEqual(harness.lockScreen.lastImage, harness.provider.image)
        let persisted = SettingsStore(paths: environment.paths).settings
        XCTAssertEqual(persisted.lastLockScreenOutcome, harness.lockScreen.outcome.summary)
    }

    @MainActor
    func testLockScreenSyncFailureDoesNotFailTheUpdate() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)
        harness.lockScreen.outcome = .failed("lock screen disk is full")

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.notifier.failures.count, 0)
        XCTAssertEqual(harness.notifier.successes.count, 1)
        let persisted = SettingsStore(paths: environment.paths).settings
        XCTAssertEqual(persisted.lastLockScreenOutcome, "lock screen disk is full")
    }

    @MainActor
    func testLockScreenSyncIsSkippedWhenDisabled() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.syncLockScreen = false }
        }

        await harness.controller.update(trigger: .launch)

        XCTAssertEqual(harness.lockScreen.syncCallCount, 0)
        let persisted = SettingsStore(paths: environment.paths).settings
        XCTAssertNil(persisted.lastLockScreenOutcome)
    }

    // MARK: - Save wallpaper

    @MainActor
    func testSaveWallpaperAsksThePanelToCopyTheSavedFile() throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.lastSavedWallpaperPath = savedURL.path
                $0.lastCopyright = "Snow in Lapland (© Photographer)"
                $0.lastImageTitle = "Dance of the Northern Lights"
            }
        }
        // The fake reports user cancellation so no Finder window is opened.
        harness.saver.result = .failure(CocoaError(.userCancelled))

        harness.controller.menuDidRequestSaveWallpaper()

        XCTAssertEqual(harness.saver.calls.count, 1)
        let call = try XCTUnwrap(harness.saver.calls.first)
        XCTAssertEqual(call.sourceURL.standardizedFileURL.path, savedURL.standardizedFileURL.path)
        XCTAssertEqual(call.suggestedName, "Snow in Lapland (© Photographer)")
        XCTAssertTrue(harness.notifier.notices.isEmpty, "cancelling the save panel must not show a notice")
    }

    @MainActor
    func testSaveWallpaperFailureShowsFailureNotice() throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.lastSavedWallpaperPath = savedURL.path }
        }
        harness.saver.result = .failure(CocoaError(.fileWriteNoPermission))

        harness.controller.menuDidRequestSaveWallpaper()

        XCTAssertEqual(harness.notifier.failures.count, 1)
        XCTAssertEqual(harness.notifier.failures.first?.title, "Could not save wallpaper")
    }

    @MainActor
    func testSaveWallpaperWithoutADownloadShowsNothingToSave() {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)

        harness.controller.menuDidRequestSaveWallpaper()

        XCTAssertEqual(harness.saver.calls.count, 0)
        XCTAssertEqual(harness.notifier.failures.count, 1)
        XCTAssertEqual(harness.notifier.failures.first?.title, "Nothing to save")
    }

    // MARK: - Open copyright link

    @MainActor
    func testOpenCopyrightWithoutALinkShowsAnInfoNotice() {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)

        // This is the safe branch: the link-present branch would open a browser.
        harness.controller.menuDidRequestOpenCopyrightLink()

        XCTAssertEqual(harness.notifier.infos.count, 1)
        XCTAssertEqual(harness.notifier.infos.first?.title, "No source link")
    }

    // MARK: - Launch at login

    @MainActor
    func testLaunchAtLoginTogglePersistsAndInstallsTheLoginItem() throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.launchAtLogin = false }
        }

        harness.controller.menuDidSetLaunchAtLogin(true)

        XCTAssertEqual(harness.loginItem.calls, [true])
        XCTAssertTrue(harness.loginItem.isEnabled)
        XCTAssertTrue(SettingsStore(paths: environment.paths).settings.launchAtLogin)
        XCTAssertTrue(harness.notifier.notices.isEmpty)
        XCTAssertEqual(harness.menu.lastState?.launchAtLogin, true)
    }

    @MainActor
    func testLaunchAtLoginToggleRevertsWhenTheLoginItemCannotBeWritten() throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.launchAtLogin = false }
        }
        harness.loginItem.error = LoginItemError.cannotWriteLaunchAgent(path: "/tmp/x", reason: "permission denied")

        harness.controller.menuDidSetLaunchAtLogin(true)

        // The checkbox must not lie: the setting reverts to the real state.
        XCTAssertFalse(SettingsStore(paths: environment.paths).settings.launchAtLogin)
        XCTAssertEqual(harness.notifier.failures.count, 1)
        XCTAssertEqual(harness.notifier.failures.first?.title, "Could not change Launch at Login")
        XCTAssertEqual(harness.menu.lastState?.launchAtLogin, false)
    }

    // MARK: - Sync lock screen toggle

    @MainActor
    func testSyncLockScreenToggleSyncsTheSavedImage() async throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        let data = TestData.jpegPayload(byteCount: 2048)
        try environment.write(data, to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.syncLockScreen = false
                $0.lastSavedWallpaperPath = savedURL.path
                $0.lastCopyright = "Saved credit"
            }
        }

        let synced = expectation(description: "lock screen sync")
        harness.lockScreen.onSync = { synced.fulfill() }

        harness.controller.menuDidSetSyncLockScreen(true)
        await fulfillment(of: [synced], timeout: 5)

        XCTAssertTrue(SettingsStore(paths: environment.paths).settings.syncLockScreen)
        XCTAssertEqual(harness.lockScreen.syncCallCount, 1)
        XCTAssertEqual(harness.lockScreen.lastImageData, data)
        XCTAssertEqual(harness.lockScreen.lastImage?.copyright, "Saved credit")
        XCTAssertEqual(harness.notifier.successes.count, 1)
        XCTAssertEqual(harness.notifier.successes.first?.title, "Lock screen sync")
    }

    @MainActor
    func testSyncLockScreenToggleOffPersistsWithoutSyncing() throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)

        harness.controller.menuDidSetSyncLockScreen(false)

        XCTAssertFalse(SettingsStore(paths: environment.paths).settings.syncLockScreen)
        XCTAssertEqual(harness.lockScreen.syncCallCount, 0)
        XCTAssertEqual(harness.menu.lastState?.syncLockScreen, false)
    }

    @MainActor
    func testSyncLockScreenWithoutASavedWallpaperInformsTheUser() async throws {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.syncLockScreen = false }
        }

        harness.controller.menuDidSetSyncLockScreen(true)
        // The async task shows the notice; give it a chance to run.
        for _ in 0..<50 where harness.notifier.infos.isEmpty {
            await Task.yield()
        }

        XCTAssertEqual(harness.lockScreen.syncCallCount, 0)
        XCTAssertEqual(harness.notifier.infos.first?.title, "Lock screen sync")
        XCTAssertEqual(
            harness.notifier.infos.first?.message,
            "Update the wallpaper once before enabling lock screen sync."
        )
    }

    // MARK: - Re-apply after display change

    @MainActor
    func testReapplyCurrentWallpaperUsesTheSavedFile() throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.lastSavedWallpaperPath = savedURL.path }
        }

        harness.controller.reapplyCurrentWallpaper()

        XCTAssertEqual(harness.wallpaper.appliedURLs, [savedURL])
    }

    @MainActor
    func testReapplyCurrentWallpaperWithoutASavedFileDoesNothing() {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment)

        harness.controller.reapplyCurrentWallpaper()

        XCTAssertTrue(harness.wallpaper.appliedURLs.isEmpty)
    }

    // MARK: - Menu state projection

    @MainActor
    func testCurrentMenuStateProjectsPersistedSettings() throws {
        let environment = makeTestEnvironment()
        let savedURL = environment.paths.path(forDayKey: "20261208")
        try environment.write(TestData.jpegPayload(), to: savedURL)
        let updated = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = makeHarness(environment: environment) { store in
            store.update {
                $0.launchAtLogin = false
                $0.syncLockScreen = false
                $0.lastImageDayKey = "20261208"
                $0.lastCopyright = "Credit"
                $0.lastCopyrightLink = "https://www.bing.com/search?q=test"
                $0.lastImageTitle = "Title"
                $0.lastUpdated = updated
                $0.lastSavedWallpaperPath = savedURL.path
            }
        }

        let state = harness.controller.currentMenuState()
        XCTAssertEqual(state.copyright, "Credit")
        XCTAssertEqual(state.copyrightLink, URL(string: "https://www.bing.com/search?q=test"))
        XCTAssertEqual(state.imageTitle, "Title")
        XCTAssertEqual(state.dayKey, "20261208")
        XCTAssertEqual(state.lastUpdated, updated)
        XCTAssertEqual(state.lastUpdatedText, "fixed")
        XCTAssertFalse(state.launchAtLogin)
        XCTAssertFalse(state.syncLockScreen)
        XCTAssertTrue(state.hasCurrentWallpaper)
        XCTAssertFalse(state.isUpdating)
        XCTAssertNil(state.statusMessage)
    }

    @MainActor
    func testHasCurrentWallpaperIsFalseWhenTheCachedFileDisappeared() {
        let environment = makeTestEnvironment()
        let harness = makeHarness(environment: environment) { store in
            store.update { $0.lastSavedWallpaperPath = "/tmp/does-not-exist-\(UUID().uuidString).jpg" }
        }

        XCTAssertFalse(harness.controller.currentMenuState().hasCurrentWallpaper)
    }

    // MARK: - Helpers

    @MainActor
    private func makeHarness(
        environment: TestEnvironment,
        fixedNow: Date = Date(timeIntervalSince1970: 1_700_000_000),
        configure: (SettingsStore) -> Void = { _ in }
    ) -> AppControllerHarness {
        let settingsStore = SettingsStore(paths: environment.paths)
        configure(settingsStore)

        let provider = FakeImageProvider()
        let wallpaper = FakeWallpaperApplier()
        let loginItem = FakeLoginItem()
        let lockScreen = FakeLockScreen()
        let notifier = FakeNotifier()
        let menu = FakeMenu()
        let saver = FakeSaver()
        let paths = environment.paths

        let controller = AppController(
            provider: provider,
            store: ImageStore(paths: paths),
            wallpaper: wallpaper,
            settings: settingsStore,
            loginItem: loginItem,
            lockScreen: lockScreen,
            notifier: notifier,
            menu: menu,
            saver: saver,
            logger: NullLogger(),
            paths: paths,
            pollInterval: 3600,
            timeFormatter: { _ in "fixed" },
            now: { fixedNow }
        )

        return AppControllerHarness(
            environment: environment,
            provider: provider,
            wallpaper: wallpaper,
            settingsStore: settingsStore,
            loginItem: loginItem,
            lockScreen: lockScreen,
            notifier: notifier,
            menu: menu,
            saver: saver,
            controller: controller,
            fixedNow: fixedNow
        )
    }
}

@MainActor
private struct AppControllerHarness {
    let environment: TestEnvironment
    let provider: FakeImageProvider
    let wallpaper: FakeWallpaperApplier
    let settingsStore: SettingsStore
    let loginItem: FakeLoginItem
    let lockScreen: FakeLockScreen
    let notifier: FakeNotifier
    let menu: FakeMenu
    let saver: FakeSaver
    let controller: AppController
    let fixedNow: Date
}
