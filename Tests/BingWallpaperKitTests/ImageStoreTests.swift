import Foundation
import XCTest
@testable import BingWallpaperKit

final class ImageStoreTests: XCTestCase {
    // MARK: - Saving

    func testSaveWritesDayKeyedFileIntoWallpapersDirectory() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let data = TestData.jpegPayload(byteCount: 1024)

        let url = try store.saveImageData(data, for: makeTestImage(dayKey: "20261208"))

        XCTAssertEqual(url, environment.paths.path(forDayKey: "20261208"))
        XCTAssertEqual(url.lastPathComponent, "bing-20261208.jpg")
        XCTAssertEqual(url.deletingLastPathComponent(), environment.paths.wallpapersDirectory)
        XCTAssertEqual(try Data(contentsOf: url), data)
        // Atomic write: only the finished file is left behind, no temp siblings.
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path),
            ["bing-20261208.jpg"]
        )
    }

    func testSaveCreatesWallpapersDirectoryOnDemand() throws {
        let environment = makeTestEnvironment()
        XCTAssertFalse(environment.exists(environment.paths.wallpapersDirectory))
        let store = ImageStore(paths: environment.paths)

        _ = try store.saveImageData(TestData.jpegPayload(byteCount: 512), for: makeTestImage())
        XCTAssertTrue(environment.exists(environment.paths.wallpapersDirectory))
    }

    func testSaveEmptyDataThrowsEmptyImageData() {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)

        XCTAssertThrowsError(try store.saveImageData(Data(), for: makeTestImage())) { error in
            XCTAssertEqual(error as? BingError, .emptyImageData)
        }
        XCTAssertFalse(environment.exists(environment.paths.wallpapersDirectory))
    }

    func testSavingSameDayAgainReplacesTheFile() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let image = makeTestImage(dayKey: "20261208")
        let first = try store.saveImageData(TestData.jpegPayload(byteCount: 512), for: image)
        let firstContents = try Data(contentsOf: first)

        let secondData = TestData.jpegPayload(byteCount: 768)
        let second = try store.saveImageData(secondData, for: image)

        XCTAssertEqual(first, second)
        XCTAssertNotEqual(firstContents, secondData)
        XCTAssertEqual(try Data(contentsOf: second), secondData)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path).count,
            1
        )
    }

    // MARK: - Lookup

    func testSavedImageURLReturnsExistingFileAndNilOtherwise() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)

        XCTAssertNil(store.savedImageURL(forDayKey: "20261208"))

        let url = try store.saveImageData(TestData.jpegPayload(byteCount: 512), for: makeTestImage(dayKey: "20261208"))
        XCTAssertEqual(store.savedImageURL(forDayKey: "20261208"), url)
        XCTAssertNil(store.savedImageURL(forDayKey: "20261207"))
    }

    func testSavedImageURLIgnoresDirectoriesWithTheExpectedName() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let directoryURL = environment.paths.path(forDayKey: "20261208")
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        XCTAssertNil(store.savedImageURL(forDayKey: "20261208"))
    }

    // MARK: - Pruning

    func testPruneKeepsCurrentWallpaperPlusNewestFiles() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let fileManager = FileManager.default
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        var urls: [String: URL] = [:]
        for (offset, dayKey) in ["20261201", "20261202", "20261203", "20261204", "20261205"].enumerated() {
            let url = environment.paths.path(forDayKey: dayKey)
            try environment.write(TestData.jpegPayload(byteCount: 64), to: url)
            try fileManager.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(Double(offset) * 60)],
                ofItemAtPath: url.path
            )
            urls[dayKey] = url
        }

        // The oldest file is the current wallpaper, so it must survive.
        let current = try XCTUnwrap(urls["20261201"])
        store.pruneSavedImages(keeping: current, maximumCount: 3)

        let remaining = Set(
            try fileManager.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path)
        )
        XCTAssertEqual(remaining, ["bing-20261201.jpg", "bing-20261204.jpg", "bing-20261205.jpg"])
    }

    func testPruneWithZeroMaximumKeepsOnlyTheCurrentWallpaper() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let fileManager = FileManager.default
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        var urls: [URL] = []
        for (offset, dayKey) in ["20261201", "20261202", "20261203"].enumerated() {
            let url = environment.paths.path(forDayKey: dayKey)
            try environment.write(TestData.jpegPayload(byteCount: 64), to: url)
            try fileManager.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(Double(offset) * 60)],
                ofItemAtPath: url.path
            )
            urls.append(url)
        }

        store.pruneSavedImages(keeping: urls.first, maximumCount: 0)

        XCTAssertEqual(
            try fileManager.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path),
            ["bing-20261201.jpg"]
        )
    }

    func testPruneWithoutCurrentWallpaperKeepsTheNewestFiles() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let fileManager = FileManager.default
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for (offset, dayKey) in ["20261201", "20261202", "20261203", "20261204"].enumerated() {
            let url = environment.paths.path(forDayKey: dayKey)
            try environment.write(TestData.jpegPayload(byteCount: 64), to: url)
            try fileManager.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(Double(offset) * 60)],
                ofItemAtPath: url.path
            )
        }

        store.pruneSavedImages(keeping: nil, maximumCount: 2)

        XCTAssertEqual(
            Set(try fileManager.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path)),
            ["bing-20261203.jpg", "bing-20261204.jpg"]
        )
    }

    func testPruneLeavesForeignFilesAndDirectoriesAlone() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let fileManager = FileManager.default
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for (offset, dayKey) in ["20261201", "20261202"].enumerated() {
            let url = environment.paths.path(forDayKey: dayKey)
            try environment.write(TestData.jpegPayload(byteCount: 64), to: url)
            try fileManager.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(Double(offset) * 60)],
                ofItemAtPath: url.path
            )
        }
        try environment.write(Data("notes".utf8), to: environment.paths.wallpapersDirectory.appendingPathComponent("notes.txt"))
        try environment.write(Data("wallpaper".utf8), to: environment.paths.wallpapersDirectory.appendingPathComponent("wallpaper.jpg"))
        try fileManager.createDirectory(
            at: environment.paths.wallpapersDirectory.appendingPathComponent("bing-folder.jpg"),
            withIntermediateDirectories: true
        )

        store.pruneSavedImages(keeping: nil, maximumCount: 1)

        let remaining = Set(
            try fileManager.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path)
        )
        // Only managed bing-*.jpg regular files are pruned; everything else is untouched.
        XCTAssertEqual(remaining, ["bing-20261202.jpg", "notes.txt", "wallpaper.jpg", "bing-folder.jpg"])
    }

    func testPruneOnMissingDirectoryIsANoOp() {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)

        // Must not throw or crash even though wallpapers/ does not exist.
        store.pruneSavedImages(keeping: nil, maximumCount: 5)
        XCTAssertFalse(environment.exists(environment.paths.wallpapersDirectory))
    }

    func testPruneNeverDeletesTheCurrentWallpaperEvenWhenItIsOldest() throws {
        let environment = makeTestEnvironment()
        let store = ImageStore(paths: environment.paths)
        let fileManager = FileManager.default
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let current = environment.paths.path(forDayKey: "20261101")
        try environment.write(TestData.jpegPayload(byteCount: 64), to: current)
        try fileManager.setAttributes([.modificationDate: baseDate], ofItemAtPath: current.path)
        for offset in 1...5 {
            let url = environment.paths.path(forDayKey: "2026120\(offset)")
            try environment.write(TestData.jpegPayload(byteCount: 64), to: url)
            try fileManager.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(Double(offset) * 3600)],
                ofItemAtPath: url.path
            )
        }

        store.pruneSavedImages(keeping: current, maximumCount: 1)

        XCTAssertEqual(
            try fileManager.contentsOfDirectory(atPath: environment.paths.wallpapersDirectory.path),
            ["bing-20261101.jpg"]
        )
    }
}
