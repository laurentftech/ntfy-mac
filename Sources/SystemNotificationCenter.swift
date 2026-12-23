// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

@preconcurrency import UserNotifications

/// `NotificationCenterClient` backed by the system notification center.
final class SystemNotificationCenter: NotificationCenterClient, @unchecked Sendable {
    private let center: UNUserNotificationCenter

    /// - Parameter delegate: becomes the center's delegate; leave nil to keep the current one.
    init(delegate: UNUserNotificationCenterDelegate? = nil) {
        center = UNUserNotificationCenter.current()
        if let delegate {
            center.delegate = delegate
        }
    }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable (Error?) -> Void) {
        center.add(request, withCompletionHandler: completion)
    }

    func notificationCategories(completion: @escaping @Sendable (Set<UNNotificationCategory>) -> Void) {
        center.getNotificationCategories(completionHandler: completion)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }

    func authorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) {
        center.getNotificationSettings { completion($0.authorizationStatus) }
    }

    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
        center.requestAuthorization(options: [.alert, .sound, .badge], completionHandler: completion)
    }

    func clearBadge() {
        center.setBadgeCount(0) { _ in }
    }
}
