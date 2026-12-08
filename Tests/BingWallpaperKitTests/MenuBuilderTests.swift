import Foundation
import XCTest
@testable import BingWallpaperKit

final class MenuBuilderTests: XCTestCase {
    // MARK: - Full state

    func testFullStateMenuOrderTitlesAndStates() throws {
        let link = try XCTUnwrap(URL(string: "https://www.bing.com/search?q=test"))
        let state = MenuState(
            copyright: "Snow in Lapland (© Photographer)",
            copyrightLink: link,
            imageTitle: "Dance of the Northern Lights",
            dayKey: "20261208",
            lastUpdated: Date(timeIntervalSince1970: 1_700_000_000),
            lastUpdatedText: "8 Dec 2026 at 22:41",
            launchAtLogin: true,
            syncLockScreen: false,
            hasCurrentWallpaper: true,
            isUpdating: false
        )

        let items = MenuBuilder.items(for: state)
        XCTAssertEqual(items.map(\.kind), [
            .action(.openCopyright),
            .info,
            .info,
            .info,
            .separator,
            .action(.update),
            .action(.saveWallpaper),
            .separator,
            .action(.toggleLaunchAtLogin),
            .action(.toggleSyncLockScreen),
            .separator,
            .action(.quit)
        ])

        // Copyright row opens the Bing source page.
        XCTAssertEqual(items[0].title, "Snow in Lapland (© Photographer)")
        XCTAssertTrue(items[0].isEnabled)
        XCTAssertEqual(items[0].toolTip, "Open https://www.bing.com/search?q=test")

        XCTAssertEqual(items[1].title, "Dance of the Northern Lights")
        XCTAssertEqual(items[2].title, "Image of the day: 20261208")
        XCTAssertEqual(items[3].title, "Last updated: 8 Dec 2026 at 22:41")

        XCTAssertEqual(items[5].title, "Update Now")
        XCTAssertTrue(items[5].isEnabled)
        XCTAssertFalse(items[5].isChecked)

        XCTAssertEqual(items[6].title, "Save Wallpaper…")
        XCTAssertTrue(items[6].isEnabled)

        XCTAssertEqual(items[8].title, "Launch at Login")
        XCTAssertTrue(items[8].isChecked)
        XCTAssertTrue(items[8].isEnabled)

        XCTAssertEqual(items[9].title, "Sync Lock Screen")
        XCTAssertFalse(items[9].isChecked)
        XCTAssertFalse(items[9].toolTip?.isEmpty ?? true)

        XCTAssertEqual(items[11].title, "Quit Bing Wallpaper")
        XCTAssertTrue(items[11].isEnabled)
    }

    // MARK: - Empty / first run state

    func testEmptyStateFallsBackToAppNameAndDisablesUnavailableActions() {
        let items = MenuBuilder.items(for: MenuState())

        XCTAssertEqual(items.map(\.kind), [
            .action(.openCopyright),
            .separator,
            .action(.update),
            .action(.saveWallpaper),
            .separator,
            .action(.toggleLaunchAtLogin),
            .action(.toggleSyncLockScreen),
            .separator,
            .action(.quit)
        ])

        XCTAssertEqual(items[0].title, "Bing Wallpaper")
        XCTAssertFalse(items[0].isEnabled, "no source link yet → copyright row disabled")
        XCTAssertEqual(items[0].toolTip, "No source link yet")

        XCTAssertEqual(items[2].title, "Update Now")
        XCTAssertTrue(items[2].isEnabled)
        XCTAssertEqual(items[3].title, "Save Wallpaper…")
        XCTAssertFalse(items[3].isEnabled, "nothing saved yet → save disabled")

        // Defaults mirror the original Windows app.
        XCTAssertTrue(items[5].isChecked)
        XCTAssertTrue(items[6].isChecked)
    }

    func testStateWithoutCopyrightDoesNotRenderInfoRows() {
        let items = MenuBuilder.items(for: MenuState(
            copyright: nil,
            imageTitle: nil,
            dayKey: nil,
            lastUpdatedText: nil,
            hasCurrentWallpaper: true
        ))

        XCTAssertFalse(items.contains { $0.kind == .info })
    }

    // MARK: - Updating state

    func testUpdatingStateDisablesUpdateAndShowsProgress() {
        let items = MenuBuilder.items(for: MenuState(isUpdating: true))

        XCTAssertEqual(items[0].title, "Fetching Bing's image of the day…")
        let updateItem = items.first { $0.kind == .action(.update) }
        XCTAssertEqual(updateItem?.title, "Updating…")
        XCTAssertEqual(updateItem?.isEnabled, false)
    }

    func testUpdatingStateKeepsAKnownCopyrightLine() {
        let items = MenuBuilder.items(for: MenuState(copyright: "Known credit", isUpdating: true))
        XCTAssertEqual(items[0].title, "Known credit")
    }

    // MARK: - Status message

    func testStatusMessageIsRenderedAsAnInfoRow() throws {
        let items = MenuBuilder.items(for: MenuState(hasCurrentWallpaper: true, statusMessage: "⚠︎ Network error"))

        let infoTitles = items.map(\.title)
        XCTAssertTrue(infoTitles.contains("⚠︎ Network error"))
        let statusIndex = try XCTUnwrap(items.firstIndex { $0.title == "⚠︎ Network error" })
        XCTAssertEqual(items[statusIndex].kind, .info)
        // The status row sits above the separator/actions.
        let firstSeparator = try XCTUnwrap(items.firstIndex { $0.kind == .separator })
        XCTAssertLessThan(statusIndex, firstSeparator)
    }

    func testEmptyStatusMessageIsNotRendered() {
        let items = MenuBuilder.items(for: MenuState(statusMessage: ""))
        XCTAssertFalse(items.contains { $0.kind == .info })
    }

    // MARK: - Text rendering (used by --dump-menu)

    func testDescribeFormatsCheckedDisabledAndInfoRows() {
        let state = MenuState(
            copyright: "Credit",
            copyrightLink: URL(string: "https://www.bing.com/"),
            imageTitle: "Title",
            launchAtLogin: false,
            syncLockScreen: false,
            hasCurrentWallpaper: false
        )
        let text = MenuBuilder.describe(MenuBuilder.items(for: state))

        XCTAssertTrue(text.contains("    Title"), "info rows are indented, got:\n\(text)")
        XCTAssertTrue(text.contains("---"))
        XCTAssertTrue(text.contains("Update Now  <update>"))
        XCTAssertTrue(text.contains("Save Wallpaper…  <saveWallpaper>  (disabled)"))
        XCTAssertTrue(text.contains("[ ] Launch at Login  <toggleLaunchAtLogin>"))
        XCTAssertTrue(text.contains("[ ] Sync Lock Screen  <toggleSyncLockScreen>"))
        XCTAssertTrue(text.contains("Quit Bing Wallpaper  <quit>"))
    }

    func testDescribeMarksCheckedItems() {
        let text = MenuBuilder.describe(MenuBuilder.items(for: MenuState(launchAtLogin: true, syncLockScreen: true)))
        XCTAssertTrue(text.contains("[x] Launch at Login  <toggleLaunchAtLogin>"))
        XCTAssertTrue(text.contains("[x] Sync Lock Screen  <toggleSyncLockScreen>"))
    }

    func testDumpedMenuContainsEveryDocumentedCommand() {
        // The smoke test asserts these exact strings from `--dump-menu`.
        let text = MenuBuilder.describe(MenuBuilder.items(for: MenuState(hasCurrentWallpaper: true)))
        for expected in ["Update Now", "Save Wallpaper", "Launch at Login", "Sync Lock Screen", "Quit Bing Wallpaper"] {
            XCTAssertTrue(text.contains(expected), "dump-menu is missing \(expected):\n\(text)")
        }
    }

    // MARK: - Constants

    func testDocumentedTitlesAreStable() {
        XCTAssertEqual(MenuBuilder.updateTitle, "Update Now")
        XCTAssertEqual(MenuBuilder.saveTitle, "Save Wallpaper…")
        XCTAssertEqual(MenuBuilder.launchAtLoginTitle, "Launch at Login")
        XCTAssertEqual(MenuBuilder.syncLockScreenTitle, "Sync Lock Screen")
        XCTAssertEqual(MenuBuilder.quitTitle, "Quit Bing Wallpaper")
    }

    func testMenuActionRawValuesAreStable() {
        XCTAssertEqual(MenuAction.update.rawValue, "update")
        XCTAssertEqual(MenuAction.saveWallpaper.rawValue, "saveWallpaper")
        XCTAssertEqual(MenuAction.openCopyright.rawValue, "openCopyright")
        XCTAssertEqual(MenuAction.toggleLaunchAtLogin.rawValue, "toggleLaunchAtLogin")
        XCTAssertEqual(MenuAction.toggleSyncLockScreen.rawValue, "toggleSyncLockScreen")
        XCTAssertEqual(MenuAction.quit.rawValue, "quit")
    }
}
