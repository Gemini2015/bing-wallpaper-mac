import AppKit
import Foundation
import XCTest
@testable import BingWallpaperKit

/// The quit callback calls `NSApp.terminate(nil)` directly (no injected seam),
/// so this test routes termination through a delegate that cancels it: the
/// callback is exercised without ever terminating the test runner.
final class AppControllerQuitTests: XCTestCase {
    private final class TerminationCancellingDelegate: NSObject, NSApplicationDelegate {
        private(set) var shouldTerminateCalls = 0

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            shouldTerminateCalls += 1
            return .terminateCancel
        }
    }

    @MainActor
    func testMenuDidRequestQuitAsksTheApplicationToTerminate() throws {
        let application = NSApplication.shared
        let delegate = TerminationCancellingDelegate()
        let previousDelegate = application.delegate
        application.delegate = delegate
        defer { application.delegate = previousDelegate }

        let environment = makeTestEnvironment()
        let logger = RecordingLogger()
        let settings = SettingsStore(paths: environment.paths)
        let controller = AppController(
            provider: FakeImageProvider(),
            store: ImageStore(paths: environment.paths),
            wallpaper: FakeWallpaperApplier(),
            settings: settings,
            loginItem: FakeLoginItem(),
            lockScreen: FakeLockScreen(),
            notifier: FakeNotifier(),
            menu: FakeMenu(),
            saver: FakeSaver(),
            logger: logger,
            paths: environment.paths
        )

        controller.menuDidRequestQuit()

        XCTAssertTrue(delegate.shouldTerminateCalls >= 1, "quit should ask the application to terminate")
        XCTAssertTrue(logger.contains(.info, "Quit requested from the menu"))
    }
}
