import Darwin
import Foundation

/// Guards against two copies of the app running at the same time. macOS usually
/// activates the existing instance for bundled apps, but the binary can also be
/// started directly (e.g. from a LaunchAgent or during development).
public final class SingleInstanceLock {
    private let fileDescriptor: Int32
    private var released = false

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        release()
    }

    public static func acquire(path: URL) -> SingleInstanceLock? {
        let descriptor = Darwin.open(path.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return SingleInstanceLock(fileDescriptor: descriptor)
    }

    public func release() {
        guard !released else { return }
        released = true
        _ = flock(fileDescriptor, LOCK_UN)
        _ = close(fileDescriptor)
    }
}
