import AppKit
import BrowserCore
import BrowserEngine
import WebKitEngine
import UserNotifications

/// Native delivery for web notifications. The bridge supplies only notifications
/// from an authorized live page; private tabs cannot submit notifications here.
@MainActor
final class SiteNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SiteNotifications()
    private let center = UNUserNotificationCenter.current()
    private weak var library: Library?

    func start(library: Library) {
        self.library = library
        center.delegate = self
    }

    func show(_ notification: WebNotification, from tab: BrowserTab, page: any EnginePage) async -> Bool {
        func isCurrent() -> Bool {
            guard WebKitEngine.siteNotificationsEnabled, let library, !tab.isPrivate, library.tab(id: tab.id) === tab,
                  library.existingController(for: tab)?.page.id == page.id,
                  page.state.url?.host()?.lowercased() == notification.host.lowercased() else { return false }
            return library.sitePermissions(for: notification.host, isPrivate: false)[EnginePermission.notifications.rawValue] == true
        }
        guard isCurrent() else { return false }
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        } else if settings.authorizationStatus != .authorized && settings.authorizationStatus != .provisional {
            return false
        }
        // The tab may have been closed while the system prompt was displayed.
        guard isCurrent() else { return false }
        let content = UNMutableNotificationContent()
        content.title = notification.title.isEmpty ? notification.host : notification.title
        content.subtitle = notification.title.isEmpty ? "" : notification.host
        content.body = notification.body
        content.sound = notification.silent ? nil : .default
        content.threadIdentifier = notification.host
        content.userInfo = ["arkTab": tab.id.uuidString, "arkPage": page.id.uuidString, "arkHost": notification.host, "arkNotification": notification.id]
        do {
            try await center.add(UNNotificationRequest(identifier: Self.identifier(tab: tab.id, id: notification.id, tag: notification.tag), content: content, trigger: nil))
            return true
        } catch { return false }
    }

    func close(tab: UUID, id: String, tag: String?) {
        let identifier = Self.identifier(tab: tab, id: id, tag: tag)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private static func identifier(tab: UUID, id: String, tag: String?) -> String {
        "ark-site|\(tab.uuidString)|\(tag.map { "tag:" + $0 } ?? "id:" + id)"
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let extensionID = info["arkExtension"] as? String,
           let notificationID = info["arkExtensionNotification"] as? String {
            await extensionClicked(extensionID: extensionID, notificationID: notificationID)
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = (info["arkTab"] as? String).flatMap(UUID.init(uuidString:)),
              let page = (info["arkPage"] as? String).flatMap(UUID.init(uuidString:)),
              let host = info["arkHost"] as? String, let notification = info["arkNotification"] as? String else { return }
        await focus(tab: id, pageID: page, host: host, notification: notification)
    }

    private func extensionClicked(extensionID: String, notificationID: String) {
        (library?.engine as? WebKitEngine)?.extensionNotificationClicked(extensionID: extensionID, notificationID: notificationID)
    }

    private func focus(tab id: UUID, pageID: UUID, host: String, notification: String) {
        guard let library, let tab = library.tab(id: id), !tab.isPrivate,
              let page = library.existingController(for: tab)?.page, page.id == pageID,
              page.state.url?.host()?.lowercased() == host.lowercased(),
              library.sitePermissions(for: host, isPrivate: false)[EnginePermission.notifications.rawValue] == true,
              let window = library.window(showing: tab) ?? library.activeWindow else { return }
        window.select(tab)
        NSApp.activate(ignoringOtherApps: true)
        window.nsWindow?.makeKeyAndOrderFront(nil)
        (library.engine as? WebNotificationsConfigurable)?.notificationClicked(notification, on: page)
    }
}
