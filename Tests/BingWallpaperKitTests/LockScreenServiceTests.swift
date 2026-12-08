import Foundation
import XCTest
@testable import BingWallpaperKit

final class LockScreenServiceTests: XCTestCase {
    func testSyncWritesCurrentJPEGAndReturnsMirroredOutcome() async throws {
        let environment = makeTestEnvironment()
        let service = LockScreenService(paths: environment.paths)
        let data = TestData.jpegPayload(byteCount: 2048)

        let outcome = await service.sync(imageData: data, image: makeTestImage())

        guard case .mirroredBySystem(let summary) = outcome else {
            return XCTFail("expected a mirroredBySystem outcome, got \(outcome)")
        }
        XCTAssertFalse(summary.isEmpty)
        XCTAssertTrue(summary.lowercased().contains("lock screen"))
        XCTAssertTrue(outcome.isSuccess)
        XCTAssertEqual(outcome.summary, summary)

        let current = environment.paths.lockScreenDirectory.appendingPathComponent("current.jpg")
        XCTAssertEqual(try Data(contentsOf: current), data)
    }

    func testSyncCreatesTheLockScreenDirectoryOnDemand() async throws {
        let environment = makeTestEnvironment()
        XCTAssertFalse(environment.exists(environment.paths.lockScreenDirectory))
        let service = LockScreenService(paths: environment.paths)

        let outcome = await service.sync(imageData: TestData.jpegPayload(byteCount: 512), image: makeTestImage())

        XCTAssertTrue(outcome.isSuccess)
        XCTAssertTrue(environment.exists(environment.paths.lockScreenDirectory.appendingPathComponent("current.jpg")))
    }

    func testSyncRemovesStaleCopiesAndKeepsOnlyCurrent() async throws {
        let environment = makeTestEnvironment()
        let directory = environment.paths.lockScreenDirectory
        let staleFiles = ["old.jpg", "bing-20260101.jpg", "wallpaper.jpeg"]
        for name in staleFiles {
            try environment.write(Data("stale".utf8), to: directory.appendingPathComponent(name))
        }
        let service = LockScreenService(paths: environment.paths)
        let data = TestData.jpegPayload(byteCount: 1024)

        let outcome = await service.sync(imageData: data, image: makeTestImage())

        XCTAssertTrue(outcome.isSuccess)
        XCTAssertEqual(relativeFilePaths(in: directory), ["current.jpg"])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("current.jpg")), data)
    }

    func testSyncOverwritesThePreviousCurrentCopy() async throws {
        let environment = makeTestEnvironment()
        let service = LockScreenService(paths: environment.paths)
        let current = environment.paths.lockScreenDirectory.appendingPathComponent("current.jpg")

        _ = await service.sync(imageData: TestData.jpegPayload(byteCount: 512), image: makeTestImage())
        let secondData = TestData.jpegPayload(byteCount: 768)
        _ = await service.sync(imageData: secondData, image: makeTestImage())

        XCTAssertEqual(try Data(contentsOf: current), secondData)
        XCTAssertEqual(relativeFilePaths(in: environment.paths.lockScreenDirectory), ["current.jpg"])
    }

    func testEmptyImageDataIsSkippedWithoutWriting() async throws {
        let environment = makeTestEnvironment()
        let service = LockScreenService(paths: environment.paths)

        let outcome = await service.sync(imageData: Data(), image: makeTestImage())

        guard case .skipped(let reason) = outcome else {
            return XCTFail("expected a skipped outcome, got \(outcome)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(outcome.isSuccess)
        XCTAssertFalse(environment.exists(environment.paths.lockScreenDirectory.appendingPathComponent("current.jpg")))
    }

    func testNonJPEGDataIsSkippedWithoutWriting() async throws {
        let environment = makeTestEnvironment()
        let service = LockScreenService(paths: environment.paths)

        let outcome = await service.sync(imageData: TestData.notJPEG, image: makeTestImage())

        guard case .skipped(let reason) = outcome else {
            return XCTFail("expected a skipped outcome, got \(outcome)")
        }
        XCTAssertTrue(reason.lowercased().contains("jpeg"))
        XCTAssertFalse(environment.exists(environment.paths.lockScreenDirectory.appendingPathComponent("current.jpg")))
    }

    func testWriteFailureIsMappedToFailed() async throws {
        let environment = makeTestEnvironment()
        // Make the lock-screen directory impossible to create: a regular file.
        try environment.write(Data("not a directory".utf8), to: environment.paths.lockScreenDirectory)
        let service = LockScreenService(paths: environment.paths)

        let outcome = await service.sync(imageData: TestData.jpegPayload(byteCount: 512), image: makeTestImage())

        guard case .failed(let reason) = outcome else {
            return XCTFail("expected a failed outcome, got \(outcome)")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(outcome.isSuccess)
    }

    func testStaleCopyCleanupLeavesNonRegularEntriesAlone() async throws {
        let environment = makeTestEnvironment()
        let directory = environment.paths.lockScreenDirectory
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("old.jpg", isDirectory: true),
            withIntermediateDirectories: true
        )
        let service = LockScreenService(paths: environment.paths)

        let outcome = await service.sync(imageData: TestData.jpegPayload(byteCount: 512), image: makeTestImage())

        XCTAssertTrue(outcome.isSuccess)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("old.jpg").path,
                isDirectory: &isDirectory
            )
        )
        XCTAssertTrue(isDirectory.boolValue)
    }
}
