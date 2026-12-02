import SwiftUI
import UserNotifications

/// Receives the device token from iOS and hands it to the app model.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static var onDeviceToken: ((String) -> Void)?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(
        _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Self.onDeviceToken?(deviceToken.map { String(format: "%02x", $0) }.joined())
    }

    func application(
        _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        print("Push registration failed: \(error.localizedDescription)")
    }

    /// While the app is open the farm shows its own banner, so the system one stays quiet.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        []
    }
}

struct NotificationPrefs: Codable, Equatable {
    var quietStart: String
    var quietEnd: String
    var mutedKinds: [String]

    enum CodingKeys: String, CodingKey {
        case quietStart = "quiet_start"
        case quietEnd = "quiet_end"
        case mutedKinds = "muted_kinds"
    }

    /// Notification kinds grouped into the handful of switches each person sees.
    struct Group: Identifiable {
        let title: String
        let kinds: [String]
        var id: String { title }
    }

    static func groups(for role: Role) -> [Group] {
        let shared = Group(title: "Milestones", kinds: ["level_up", "evolution", "joined"])
        switch role {
        case .caretaker:
            return [
                Group(title: "New chores and tasks", kinds: ["new_chore", "new_special"]),
                Group(title: "Reminders from Ita", kinds: ["due_soon", "need_low", "streak_risk"]),
                Group(
                    title: "Hearts, notes and rewards",
                    kinds: ["heart", "note", "touch_up", "surprise_awarded", "honored", "love"]),
                Group(title: "How your partner is feeling", kinds: ["happiness"]),
                shared,
            ]
        case .keeper:
            return [
                Group(title: "Finished chores", kinds: ["task_done"]),
                Group(
                    title: "Chores and tasks your partner adds or changes",
                    kinds: ["new_chore", "new_special", "chore_changed"]),
                Group(title: "Surprises and rewards", kinds: ["surprise", "redeemed", "reward_removed"]),
                Group(title: "Love notes", kinds: ["love"]),
                shared,
            ]
        }
    }

    func isOn(_ group: Group) -> Bool { !group.kinds.contains { mutedKinds.contains($0) } }

    mutating func set(_ group: Group, on: Bool) {
        mutedKinds.removeAll { group.kinds.contains($0) }
        if !on { mutedKinds += group.kinds }
    }
}
