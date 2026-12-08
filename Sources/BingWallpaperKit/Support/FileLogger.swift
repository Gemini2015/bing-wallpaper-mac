import Foundation

/// Appends log lines to a file (best effort) and optionally mirrors them to
/// stderr, which is handy when running the app from a terminal.
public final class FileLogger: Logging, @unchecked Sendable {
    private let fileURL: URL?
    private let minimumLevel: LogLevel
    private let echoToStderr: Bool
    private let lock = NSLock()
    private let dateFormatter: ISO8601DateFormatter

    public init(fileURL: URL?, minimumLevel: LogLevel = .info, echoToStderr: Bool = false) {
        self.fileURL = fileURL
        self.minimumLevel = minimumLevel
        self.echoToStderr = echoToStderr
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        self.dateFormatter = formatter
    }

    /// Logger used by the GUI app, writing to the support directory.
    public static func standard(paths: AppPaths, echoToStderr: Bool = false) -> FileLogger {
        try? paths.prepareDirectories()
        return FileLogger(fileURL: paths.logFile, minimumLevel: .info, echoToStderr: echoToStderr)
    }

    public func log(_ level: LogLevel, _ message: String) {
        guard level >= minimumLevel else { return }
        let line = "\(dateFormatter.string(from: Date())) [\(level.rawValue.uppercased())] \(message)\n"
        if echoToStderr {
            FileHandle.standardError.write(Data(line.utf8))
        }
        lock.lock()
        defer { lock.unlock() }
        guard let fileURL else { return }
        rotateIfNeeded()
        do {
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: Data(line.utf8))
                return
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            // Logging must never take the app down.
        }
    }

    /// Keeps the log file below roughly 1 MB by rotating it once.
    private func rotateIfNeeded() {
        guard let fileURL else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes?[.size] as? NSNumber, size.intValue > 1_048_576 else { return }
        let backup = fileURL.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: fileURL, to: backup)
    }

    /// Reads the tail of the log file (used by tests and troubleshooting).
    public func tail(lineCount: Int) -> String {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return "" }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(lineCount).joined(separator: "\n")
    }
}
