import UserNotifications
import os

/// Runs before a push is shown when send-push marks it `mutable-content`,
/// which it does for the ones somebody is behind. It puts his picture on it.
///
/// Every way out of here ends with the push being shown. Without his picture
/// it still says the same words, under the app's icon.
final class NotificationService: UNNotificationServiceExtension {
    private typealias Show = (UNNotificationContent) -> Void

    /// Emptied by whoever shows the push, so it is shown once: iOS may call
    /// time while the picture is still on its way.
    private let show = OSAllocatedUnfairLock<Show?>(uncheckedState: nil)
    private var asItCame: UNNotificationContent?
    private var dressing: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let content = request.content
        asItCame = content
        show.withLockUnchecked { $0 = contentHandler }
        dressing = Task { finish(with: await PersonNotification.dressed(content)) }
    }

    override func serviceExtensionTimeWillExpire() {
        dressing?.cancel()
        if let asItCame { finish(with: asItCame) }
    }

    private func finish(with content: UNNotificationContent) {
        let show = show.withLockUnchecked { waiting in
            defer { waiting = nil }
            return waiting
        }
        show?(content)
    }
}
