import Foundation
import XCTest
@testable import BingWallpaperKit

final class LoginItemManagerTests: XCTestCase {
    // MARK: - Plist contents

    func testLaunchAgentPlistContents() {
        let executablePath = "/Applications/Bing Wallpaper.app/Contents/MacOS/BingWallpaper"
        let plist = LoginItemManager.makeLaunchAgentPlist(
            executablePath: executablePath,
            label: AppInfo.launchAgentLabel
        )

        XCTAssertEqual(plist["Label"] as? String, "com.bingwallpaper.mac.launchagent")
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [executablePath, "--hidden"])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["ProcessType"] as? String, "Interactive")
    }

    // MARK: - Enable / disable against an injected LaunchAgents directory

    func testEnableWritesPlistIntoInjectedLaunchAgentsDirectory() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)

        XCTAssertFalse(manager.isEnabled)
        try manager.setEnabled(true)
        XCTAssertTrue(manager.isEnabled)

        let plistURL = environment.paths.launchAgentFile
        XCTAssertEqual(plistURL.lastPathComponent, "com.bingwallpaper.mac.launchagent.plist")
        XCTAssertTrue(plistURL.path.hasPrefix(environment.root.path), "plist escaped the temp directory: \(plistURL.path)")
        XCTAssertTrue(environment.exists(plistURL))

        let plist = try readPropertyList(at: plistURL)
        XCTAssertEqual(plist["Label"] as? String, AppInfo.launchAgentLabel)
        XCTAssertEqual(plist["ProgramArguments"] as? [String] ?? [], [resolvedPath(executable), "--hidden"])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["ProcessType"] as? String, "Interactive")

        // Only the expected file was written into the injected directory.
        XCTAssertEqual(
            relativeFilePaths(in: environment.paths.launchAgentsDirectory),
            ["com.bingwallpaper.mac.launchagent.plist"]
        )
    }

    func testEnabledPlistIsValidXMLPropertyList() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)
        try manager.setEnabled(true)

        let data = try Data(contentsOf: environment.paths.launchAgentFile)
        let prefix = String(decoding: data.prefix(5), as: UTF8.self)
        XCTAssertEqual(prefix, "<?xml")
        XCTAssertNoThrow(try PropertyListSerialization.propertyList(from: data, options: [], format: nil))
    }

    func testDisableRemovesThePlist() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)

        try manager.setEnabled(true)
        XCTAssertTrue(manager.isEnabled)

        try manager.setEnabled(false)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(environment.exists(environment.paths.launchAgentFile))
        XCTAssertEqual(relativeFilePaths(in: environment.paths.launchAgentsDirectory), [])
    }

    func testDisableWhenNotInstalledIsANoOp() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)

        XCTAssertNoThrow(try manager.setEnabled(false))
        XCTAssertFalse(manager.isEnabled)
    }

    // MARK: - Idempotency and relocations

    func testEnableDoesNotRewriteThePlistWhenNothingChanged() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)
        try manager.setEnabled(true)

        let plistURL = environment.paths.launchAgentFile
        // Mark the file so a rewrite would be observable.
        let sentinelDate = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: sentinelDate], ofItemAtPath: plistURL.path)
        let contentsBefore = try Data(contentsOf: plistURL)

        try manager.setEnabled(true)

        let attributes = try FileManager.default.attributesOfItem(atPath: plistURL.path)
        let modificationDate = try XCTUnwrap(attributes[.modificationDate] as? Date)
        XCTAssertEqual(modificationDate, sentinelDate, "an unchanged plist must not be rewritten")
        XCTAssertEqual(try Data(contentsOf: plistURL), contentsBefore)
    }

    func testEnableRewritesThePlistWhenTheExecutablePathChanges() throws {
        let environment = makeTestEnvironment()
        let binDirectory = environment.root.appendingPathComponent("bin", isDirectory: true)
        let oldExecutable = try makeExecutable(in: binDirectory, name: "BingWallpaper-old")
        let newExecutable = try makeExecutable(in: binDirectory, name: "BingWallpaper-new")

        let oldManager = LoginItemManager(paths: environment.paths, executableURL: oldExecutable)
        try oldManager.setEnabled(true)
        let oldArguments = try readPropertyList(at: environment.paths.launchAgentFile)["ProgramArguments"] as? [String]
        XCTAssertEqual(oldArguments?.first, resolvedPath(oldExecutable))

        let newManager = LoginItemManager(paths: environment.paths, executableURL: newExecutable)
        XCTAssertTrue(newManager.isEnabled)
        try newManager.setEnabled(true)

        let newArguments = try readPropertyList(at: environment.paths.launchAgentFile)["ProgramArguments"] as? [String]
        XCTAssertEqual(newArguments?.first, resolvedPath(newExecutable))
        XCTAssertEqual(newArguments?.dropFirst().first, "--hidden")
    }

    func testRelativeExecutablePathIsResolvedAgainstTheCurrentDirectory() throws {
        let environment = makeTestEnvironment()
        let binDirectory = environment.root.appendingPathComponent("bin", isDirectory: true)
        let executable = try makeExecutable(in: binDirectory)

        // `CommandLine.arguments[0]` can be relative when the binary is started
        // as `./build/.../BingWallpaper`; launchd needs an absolute path.
        let previousDirectory = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(environment.root.path))
        defer { _ = FileManager.default.changeCurrentDirectoryPath(previousDirectory) }

        let relativeURL = try XCTUnwrap(URL(string: "bin/BingWallpaper"))
        XCTAssertFalse(relativeURL.path.hasPrefix("/"))
        let manager = LoginItemManager(paths: environment.paths, executableURL: relativeURL)
        try manager.setEnabled(true)

        let arguments = try XCTUnwrap(
            try readPropertyList(at: environment.paths.launchAgentFile)["ProgramArguments"] as? [String]
        )
        let program = try XCTUnwrap(arguments.first)
        XCTAssertTrue(program.hasPrefix("/"), "launchd requires an absolute path, got \(program)")
        XCTAssertEqual(program, resolvedPath(executable))
    }

    // MARK: - Failure mapping

    func testEnableThrowsWhenTheExecutableDoesNotExist() throws {
        let environment = makeTestEnvironment()
        let missing = environment.root.appendingPathComponent("bin/does-not-exist")
        let manager = LoginItemManager(paths: environment.paths, executableURL: missing)

        XCTAssertThrowsError(try manager.setEnabled(true)) { error in
            guard case LoginItemError.executableNotFound(let path) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(path, resolvedPath(missing))
        }
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(environment.exists(environment.paths.launchAgentFile))
    }

    func testEnableThrowsWhenTheExecutablePathIsADirectory() throws {
        let environment = makeTestEnvironment()
        let directory = environment.root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manager = LoginItemManager(paths: environment.paths, executableURL: directory)

        XCTAssertThrowsError(try manager.setEnabled(true)) { error in
            guard case LoginItemError.executableNotFound = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertFalse(manager.isEnabled)
    }

    // MARK: - Isolation

    func testNoLaunchAgentIsWrittenOutsideTheInjectedDirectory() throws {
        let environment = makeTestEnvironment()
        let executable = try makeExecutable(in: environment.root.appendingPathComponent("bin", isDirectory: true))
        let manager = LoginItemManager(paths: environment.paths, executableURL: executable)
        try manager.setEnabled(true)

        // Everything this manager wrote must live inside the injected temp dir.
        XCTAssertEqual(
            relativeFilePaths(in: environment.root),
            [
                "LaunchAgents/com.bingwallpaper.mac.launchagent.plist",
                "bin/BingWallpaper"
            ]
        )
    }

    // MARK: - Helpers

    @discardableResult
    private func makeExecutable(in directory: URL, name: String = "BingWallpaper") throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data("#!/bin/sh\nexit 0\n".utf8)))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// `LoginItemManager` resolves symlinks (e.g. /var → /private/var).
    private func resolvedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
