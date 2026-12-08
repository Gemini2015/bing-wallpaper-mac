import Foundation

// OWNER: settings-startup task.

/// Errors thrown when the login item cannot be installed or removed. The
/// messages include the affected path and the underlying reason so the menu
/// can show something actionable.
public enum LoginItemError: Error, LocalizedError {
    case emptyExecutablePath
    case executableNotFound(path: String)
    case cannotCreateDirectory(path: String, reason: String)
    case cannotEncodePropertyList(reason: String)
    case cannotWriteLaunchAgent(path: String, reason: String)
    case cannotRemoveLaunchAgent(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .emptyExecutablePath:
            return "Could not determine the path of the \(AppInfo.name) executable."
        case .executableNotFound(let path):
            return "Could not find a runnable \(AppInfo.name) executable at \(path)."
        case .cannotCreateDirectory(let path, let reason):
            return "Could not create the LaunchAgents folder at \(path): \(reason)"
        case .cannotEncodePropertyList(let reason):
            return "Could not build the login item property list: \(reason)"
        case .cannotWriteLaunchAgent(let path, let reason):
            return "Could not write the login item at \(path): \(reason)"
        case .cannotRemoveLaunchAgent(let path, let reason):
            return "Could not remove the login item at \(path): \(reason)"
        }
    }
}

/// Manages the LaunchAgent that starts the app when the user logs in.
///
/// `SMAppService.mainApp` is deliberately not used: it only works for a
/// properly codesigned/bundled app, and this app is an ad-hoc signed local
/// build that must also run straight from `.build/`. A per-user LaunchAgent
/// plist in `~/Library/LaunchAgents` needs no admin rights and is inspectable
/// by users and the smoke tests.
///
/// The agent is *installed*, not started: no `launchctl bootstrap` is issued on
/// enable because `RunAtLoad` starts it at the next login, and bootstrapping
/// immediately would spawn a second copy of an already running app.
public final class LoginItemManager: LoginItemControlling {
    public init(paths: AppPaths, executableURL: URL = URL(fileURLWithPath: CommandLine.arguments.first ?? ""), fileManager: FileManager = .default) {
        self.paths = paths
        self.executableURL = executableURL
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let executableURL: URL
    private let fileManager: FileManager

    /// The login item is enabled exactly when the LaunchAgent plist exists.
    public var isEnabled: Bool {
        fileManager.fileExists(atPath: paths.launchAgentFile.path)
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try installLaunchAgent()
        } else {
            try removeLaunchAgent()
        }
    }

    // MARK: - Enable

    private func installLaunchAgent() throws {
        let executablePath = resolvedExecutablePath
        guard !executablePath.isEmpty else {
            throw LoginItemError.emptyExecutablePath
        }
        // A login item that points at a directory (e.g. when the process was
        // started without a usable argv[0]) or at a deleted app would silently
        // fail at the next login; reject it now with an actionable message.
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: executablePath, isDirectory: &isDirectory)
        guard exists, !isDirectory.boolValue else {
            throw LoginItemError.executableNotFound(path: executablePath)
        }

        let plistURL = paths.launchAgentFile
        let plist = Self.makeLaunchAgentPlist(executablePath: executablePath, label: AppInfo.launchAgentLabel)

        // Already installed with the same executable? Rewriting an identical
        // plist would only churn the file (and launchd's cache), so skip it.
        if plistMatches(plist, at: plistURL) {
            return
        }

        let directory = plistURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw LoginItemError.cannotCreateDirectory(path: directory.path, reason: error.localizedDescription)
        }

        let data: Data
        do {
            data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        } catch {
            throw LoginItemError.cannotEncodePropertyList(reason: error.localizedDescription)
        }

        do {
            try data.write(to: plistURL, options: .atomic)
        } catch {
            throw LoginItemError.cannotWriteLaunchAgent(path: plistURL.path, reason: error.localizedDescription)
        }
    }

    /// Compares the plist already on disk with the one we would write. This is
    /// how a moved app gets picked up: when the recorded executable path no
    /// longer matches the one we are running from, the file is rewritten.
    private func plistMatches(_ desired: [String: Any], at plistURL: URL) -> Bool {
        guard let data = try? Data(contentsOf: plistURL) else { return false }
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let existing = object as? [String: Any] else {
            return false
        }
        guard existing["Label"] as? String == desired["Label"] as? String else { return false }
        guard existing["ProgramArguments"] as? [String] == desired["ProgramArguments"] as? [String] else { return false }
        guard existing["RunAtLoad"] as? Bool == desired["RunAtLoad"] as? Bool else { return false }
        return true
    }

    /// Absolute, symlink-free path of the executable that should start at login.
    /// `CommandLine.arguments[0]` can be relative (e.g. when invoked as
    /// `.build/debug/BingWallpaper` from a terminal), so resolve it against the
    /// current directory; launchd requires an absolute path.
    private var resolvedExecutablePath: String {
        let rawPath = executableURL.path
        guard !rawPath.isEmpty else { return "" }
        let absoluteURL: URL
        if rawPath.hasPrefix("/") {
            absoluteURL = URL(fileURLWithPath: rawPath)
        } else {
            let base = URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
            absoluteURL = URL(fileURLWithPath: rawPath, relativeTo: base)
        }
        return absoluteURL.standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: - Disable

    private func removeLaunchAgent() throws {
        let plistURL = paths.launchAgentFile
        if fileManager.fileExists(atPath: plistURL.path) {
            do {
                try fileManager.removeItem(at: plistURL)
            } catch {
                throw LoginItemError.cannotRemoveLaunchAgent(path: plistURL.path, reason: error.localizedDescription)
            }
        }
        // Deleting the plist only takes effect at the next login; unload the
        // currently loaded agent too. Best effort: the service may not be
        // loaded at all, and a failure here must not fail the toggle.
        bootoutLoadedAgent()
    }

    private func bootoutLoadedAgent() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())/\(AppInfo.launchAgentLabel)"]
        process.standardInput = FileHandle.nullDevice
        // Keep CLI stdout/stderr clean and the helper silent.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // launchctl is unavailable or refused; the plist removal above is
            // what actually disables the login item from now on.
        }
    }

    // MARK: - Property list

    /// Builds the LaunchAgent property list contents (exposed for tests).
    ///
    /// `--hidden` starts the app without showing any window; the login agent is
    /// a menu bar only app, so this is also how the Finder launch behaves.
    public static func makeLaunchAgentPlist(executablePath: String, label: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath, "--hidden"],
            "RunAtLoad": true,
            "ProcessType": "Interactive"
        ]
    }
}
