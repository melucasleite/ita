import Foundation
import GameCore

/// What the home-screen widget needs to draw Ita without touching the network.
/// The app saves one whenever the farm refreshes; the widget works out decay itself.
struct WidgetSnapshot: Codable, Equatable {
    static let appGroup = "group.us.lucasleite.mikaelagochi"
    private static let key = "farm-snapshot"

    var name: String
    var stage: Int
    var needs: [String: Double]
    var needsUpdatedAt: Date
    var streak: Int
    var hearts: Int
    var openTasks: Int
    /// Changes whenever Ita's appearance does, so the widget knows to redraw.
    var look = ""

    /// Where the app leaves Ita's current picture for the widget.
    static var spriteURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("mika.png")
    }

    var needValues: Needs {
        Needs(
            values: Dictionary(
                uniqueKeysWithValues: NeedKind.allCases.map { ($0, needs[$0.rawValue] ?? 0) }),
            updatedAt: needsUpdatedAt)
    }

    static func load() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.appGroup)?.set(data, forKey: Self.key)
    }

    static func clear() {
        UserDefaults(suiteName: appGroup)?.removeObject(forKey: key)
    }

    static let preview = WidgetSnapshot(
        name: "Ita", stage: 0,
        needs: ["cozy": 80, "fed": 45, "fresh": 70, "garden": 90, "together": 60],
        needsUpdatedAt: .now, streak: 4, hearts: 120, openTasks: 3)
}
