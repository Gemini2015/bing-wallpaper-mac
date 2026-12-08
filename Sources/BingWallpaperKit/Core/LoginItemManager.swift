import Foundation

// OWNER: settings-startup task.

/// Manages the LaunchAgent that starts the app when the user logs in.
public final class LoginItemManager: LoginItemControlling {
    public init(paths: AppPaths, executableURL: URL = URL(fileURLWithPath: CommandLine.arguments.first ?? ""), fileManager: FileManager = .default) {
        self.paths = paths
        self.executableURL = executableURL
        self.fileManager = fileManager
    }

    private let paths: AppPaths
    private let executableURL: URL
    private let fileManager: FileManager

    public var isEnabled: Bool {
        fileManager.fileExists(atPath: paths.launchAgentFile.path)
    }

    public func setEnabled(_ enabled: Bool) throws {
    }

    /// Builds the LaunchAgent property list (exposed for tests).
    public static func makeLaunchAgentPlist(executablePath: String, label: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath, "--hidden"],
            "RunAtLoad": true,
            "ProcessType": "Interactive"
        ]
    }
}
