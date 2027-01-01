import UserNotifications

/// Делегат уведомлений: баннер в foreground и deep-link (вкладка + абонент)
/// из тапа по уведомлению. Устанавливается делегатом центра в VidikonApp.init.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    private let model: VidikonModel

    init(model: VidikonModel) {
        self.model = model
        super.init()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Без этого уведомления молча подавлялись, пока приложение открыто.
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Только обычный тап: dismiss/clear не должны открывать вкладку.
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            completionHandler()
            return
        }
        let info = response.notification.request.content.userInfo
        let tab = info[NotificationPoster.openTab] as? String
        let profileId = info[NotificationPoster.profileId] as? String
        let openTopUp = notificationUserInfoFlag(info[NotificationPoster.openTopUp])
        let topUpAmount = info[NotificationPoster.topUpAmount] as? String
        let target = model
        Task { @MainActor in
            target.enqueueNotificationOpen(
                tab: tab,
                profileId: profileId,
                openTopUp: openTopUp,
                topUpAmount: topUpAmount
            )
        }
        completionHandler()
    }
}
