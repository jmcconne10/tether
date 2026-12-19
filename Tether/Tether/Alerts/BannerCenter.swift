import UserNotifications

/// macOS notifications: permission, show, replace, remove and clicks (M7 plan decisions 7 and 8). Text is project,
/// agent and state only, never a prompt or command, because it can show on a locked screen.
@MainActor
final class BannerCenter: NSObject, UNUserNotificationCenterDelegate {
    /// Called with the identifier of a clicked notification.
    var onClick: ((String) -> Void)?

    private let center = UNUserNotificationCenter.current()

    /// Must run before the app finishes launching, or macOS drops a click that launched Tether.
    func start() {
        center.delegate = self
    }

    /// Asks macOS for permission; it shows its prompt only the first time. No `.sound`: Tether plays its own.
    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert])) ?? false
    }

    /// What macOS currently does with Tether's notifications. `blocked`: the user said no, or they're allowed but shown
    /// neither on the desktop nor in Notification Center. macOS can accept a notification without an error and still
    /// show nothing (seen 2026-12-19), so a successful `show` proves nothing.
    func permission() async -> (blocked: Bool, summary: String) {
        let settings = await center.notificationSettings()
        let invisible = settings.alertStyle == .none && settings.notificationCenterSetting != .enabled
        return (settings.authorizationStatus == .denied || invisible,
                "status \(settings.authorizationStatus.rawValue), style \(settings.alertStyle.rawValue), "
                    + "center \(settings.notificationCenterSetting.rawValue)")
    }

    /// Shows a notification, replacing any earlier one with the same identifier.
    func show(id: String, title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func removeAll() {
        center.removeAllDeliveredNotifications()
    }

    func remove(ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Without this, macOS hides a notification while its own app is active (e.g. the menu is open).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let id = response.notification.request.identifier
        await MainActor.run { onClick?(id) }
    }
}
