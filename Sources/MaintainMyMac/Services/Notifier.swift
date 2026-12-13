import Foundation
import AppKit
import UserNotifications

/// macOS notifications (the banners at the top right), with action buttons. Fails quietly when
/// the app isn't running from a proper bundle (e.g. invoked as a bare binary).
enum Notifier {
    enum Kind: String {
        case memory, junk, junkCleaned, leak
    }
    enum Action: String {
        case freeMemory, cleanJunk, reviewJunk
    }

    private static var available: Bool { Bundle.main.bundleIdentifier != nil }

    /// Registers the action buttons and who handles taps on them. Call at launch.
    @MainActor static func configure() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationHandler.shared
        let free = UNNotificationAction(identifier: Action.freeMemory.rawValue, title: "Free Up Memory", options: [.foreground])
        let clean = UNNotificationAction(identifier: Action.cleanJunk.rawValue, title: "Clean Now", options: [])
        let review = UNNotificationAction(identifier: Action.reviewJunk.rawValue, title: "Review", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Kind.memory.rawValue, actions: [free], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.junk.rawValue, actions: [clean, review], intentIdentifiers: []),
        ])
    }

    /// Posts a notification. One per kind is kept (a newer memory alert replaces the older one),
    /// except leaks, which are one per app.
    static func send(_ kind: Kind, title: String, body: String, id: String? = nil) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = kind.rawValue
        let request = UNNotificationRequest(identifier: id ?? kind.rawValue, content: content, trigger: nil)
        // Asks only if macOS has never asked (the welcome normally has); never shows the prompt twice.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
    }
}

/// Handles taps on notifications and their buttons, with or without the window open.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationHandler()

    /// Banners show even while the app is in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let kind = Notifier.Kind(rawValue: response.notification.request.content.categoryIdentifier)
        let action = Notifier.Action(rawValue: response.actionIdentifier)
        Task { @MainActor in
            let state = AppState.shared
            switch (action, kind) {
            case (.freeMemory, _):
                WindowRouter.showMain(tab: .memory)
                state.requestFreeMemory()
            case (.cleanJunk, _):
                await state.watcher.cleanJunkNow()
            case (.reviewJunk, _), (nil, .junk?), (nil, .junkCleaned?):
                WindowRouter.showMain(tab: .junk)
            case (nil, .memory?), (nil, .leak?):
                WindowRouter.showMain(tab: .memory)
            default:
                WindowRouter.showMain()
            }
            completionHandler()
        }
    }
}
