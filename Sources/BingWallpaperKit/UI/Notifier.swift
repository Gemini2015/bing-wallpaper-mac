import AppKit
@preconcurrency import UserNotifications

// OWNER: menu-ui task.

/// Shows a short confirmation or error notice after an update.
///
/// The primary path is the in-process toast (`ToastPresenter`): it needs no
/// notification permission and works in every launch mode. When the app runs
/// from a real `.app` bundle and the user has already authorized notifications,
/// the same notice is additionally posted as a Notification Center banner. That
/// path is strictly best-effort: it is skipped when unbundled (`swift run`, CLI
/// commands) and it never prevents the toast from being shown.
@MainActor
public final class Notifier: Notifying {
    private let toast: ToastPresenter

    public init() {
        self.toast = ToastPresenter()
    }

    public func show(_ kind: NoticeKind, title: String, message: String) {
        // Keep the stderr trace: it is handy when running the binary from a
        // terminal and mirrors what the toast displays.
        FileHandle.standardError.write(Data("[notice] \(title): \(message)\n".utf8))
        toast.show(kind: kind, title: title, message: message)
        postNotificationBannerIfPossible(title: title, message: message)
    }

    // MARK: - Optional Notification Center integration

    /// `UNUserNotificationCenter.current()` is only safe inside a real bundle; in
    /// a plain executable it raises an Objective-C exception that cannot be
    /// caught from Swift. Both guards are therefore checked up front.
    private static var canUseUserNotifications: Bool {
        let bundle = Bundle.main
        guard bundle.bundleIdentifier != nil else { return false }
        return bundle.bundleURL.pathExtension.lowercased() == "app"
    }

    private func postNotificationBannerIfPossible(title: String, message: String) {
        guard Self.canUseUserNotifications else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        let request = UNNotificationRequest(
            identifier: "\(AppInfo.bundleIdentifier).notice.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )

        // Only post when the user already allowed notifications: never trigger a
        // permission prompt from a routine wallpaper update.
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            center.add(request) { error in
                guard let error else { return }
                FileHandle.standardError.write(Data("[notice] could not post notification: \(error.localizedDescription)\n".utf8))
            }
        }
    }
}
