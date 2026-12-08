import AppKit

// OWNER: menu-ui task.

/// Shows a short confirmation or error notice after an update.
@MainActor
public final class Notifier: Notifying {
    public init() {}

    public func show(_ kind: NoticeKind, title: String, message: String) {
        FileHandle.standardError.write(Data("[notice] \(title): \(message)\n".utf8))
    }
}
