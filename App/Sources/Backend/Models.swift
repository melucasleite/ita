import Foundation
import GameCore
import Supabase

enum Backend {
    static let client: SupabaseClient = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard
            let urlString = info["SupabaseURL"] as? String, let url = URL(string: urlString),
            let key = info["SupabaseKey"] as? String, !key.isEmpty
        else {
            fatalError("Set SUPABASE_URL and SUPABASE_KEY in App/Config/Secrets.xcconfig")
        }
        return SupabaseClient(supabaseURL: url, supabaseKey: key)
    }()
}

/// Calendar days travel as "yyyy-MM-dd" strings, exactly as Postgres sends them.
enum Day {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ string: String) -> Date? { formatter.date(from: string) }
    static var today: String { string(.now) }
}

enum Role: String, Codable, CaseIterable {
    case keeper, caretaker

    var title: String { self == .keeper ? "Keeper" : "Caretaker" }
    var blurb: String {
        self == .keeper ? "I set the chores and rewards" : "I do the chores and keep Ita happy"
    }
}

enum TaskKind: String, Codable {
    case chore, special, surprise
}

enum TaskStatus: String, Codable {
    case open, done
    case touchUp = "touch_up"
}

enum Recurrence: String, Codable, CaseIterable {
    case daily, weekly, once

    var title: String {
        switch self {
        case .daily: "Every day"
        case .weekly: "Weekly"
        case .once: "Just once"
        }
    }
}

struct Profile: Codable, Identifiable, Equatable {
    let id: UUID
    let householdId: UUID
    let role: Role
    var displayName: String

    enum CodingKeys: String, CodingKey {
        case id, role
        case householdId = "household_id"
        case displayName = "display_name"
    }
}

struct Household: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let inviteCode: String
    let timezone: String

    enum CodingKeys: String, CodingKey {
        case id, name, timezone
        case inviteCode = "invite_code"
    }
}

struct Chore: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var category: NeedKind
    var points: Int
    var recurrence: Recurrence
    var weekdays: [Int]
    var dueDate: String?
    var dueTime: String
    var active: Bool
    /// Where it sits in the Routine list. Today's to-do follows the same order.
    var position: Int

    enum CodingKeys: String, CodingKey {
        case id, title, category, points, recurrence, weekdays, active, position
        case dueDate = "due_date"
        case dueTime = "due_time"
    }

    var schedule: String {
        switch recurrence {
        case .daily: return "Every day"
        case .once: return dueDate.flatMap(Day.date)?.formatted(.dateTime.month().day()) ?? "Once"
        case .weekly:
            let symbols = Calendar.current.shortWeekdaySymbols
            return weekdays.sorted().map { symbols[$0] }.joined(separator: " ")
        }
    }
}

struct TaskItem: Codable, Identifiable, Equatable {
    let id: UUID
    let choreId: UUID?
    let kind: TaskKind
    let title: String
    let category: NeedKind
    let points: Int
    let dueDay: String
    let dueAt: Date
    let status: TaskStatus
    let rewarded: Bool
    let completedAt: Date?
    let hearted: Bool
    let bonusPoints: Int
    let note: String?
    let photoPath: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, category, points, status, rewarded, hearted, note
        case choreId = "chore_id"
        case dueDay = "due_day"
        case dueAt = "due_at"
        case completedAt = "completed_at"
        case bonusPoints = "bonus_points"
        case photoPath = "photo_path"
    }

    var isDone: Bool { status == .done }
}

struct FarmState: Codable, Equatable {
    let name: String
    let xp: Int
    let level: Int
    let hearts: Int
    let specialsDone: Int
    let stage: Int
    let cozy: Double
    let fed: Double
    let fresh: Double
    let garden: Double
    let together: Double
    let needsUpdatedAt: Date
    let streak: Int
    let streakLastDay: String?
    let rainyWeek: String?
    let equipped: [String: String]
    let health: Int
    /// What the keeper last said about her own happiness (1...5), if she has said anything.
    let keeperHappiness: Int?
    let keeperHappinessNote: String?
    let keeperHappinessAt: Date?

    enum CodingKeys: String, CodingKey {
        case name, xp, level, hearts, stage, cozy, fed, fresh, garden, together, streak, equipped, health
        case keeperHappiness = "keeper_happiness"
        case keeperHappinessNote = "keeper_happiness_note"
        case keeperHappinessAt = "keeper_happiness_at"
        case specialsDone = "specials_done"
        case needsUpdatedAt = "needs_updated_at"
        case streakLastDay = "streak_last_day"
        case rainyWeek = "rainy_week"
    }

    var needs: Needs {
        Needs(
            values: [.cozy: cozy, .fed: fed, .fresh: fresh, .garden: garden, .together: together],
            updatedAt: needsUpdatedAt)
    }

    var stageValue: Stage { Stage(rawValue: stage) ?? .sprout }

    var happiness: Happiness? { keeperHappiness.flatMap(Happiness.init(rawValue:)) }

    var streakValue: Streak {
        Streak(
            count: streak,
            lastDay: streakLastDay.flatMap(Day.date),
            rainyWeek: rainyWeek.flatMap(Day.date))
    }
}

/// How the keeper says she is feeling overall. She sets it herself; nothing in
/// the game computes it or moves it. The phrases match `private.set_happiness`.
enum Happiness: Int, CaseIterable, Identifiable {
    case hardDay = 1, low, okay, happy, overTheMoon

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .hardDay: "Hard day"
        case .low: "A bit low"
        case .okay: "Okay"
        case .happy: "Happy"
        case .overTheMoon: "Over the moon"
        }
    }

    /// Finishes the sentence "<name> is …".
    var phrase: String {
        switch self {
        case .hardDay: "having a hard day"
        case .low: "feeling a bit low"
        case .okay: "doing okay"
        case .happy: "feeling happy"
        case .overTheMoon: "over the moon"
        }
    }
}

/// A reward in the gallery. One unlocks at every 1,000 hearts and at every
/// evolution; the keeper decides what it is and gives it when she likes.
struct Gift: Codable, Identifiable, Equatable {
    enum Source: String, Codable { case hearts, stage }
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case photo, doodle, message
        var id: String { rawValue }
        var title: String {
            switch self {
            case .photo: "A photo"
            case .doodle: "A doodle"
            case .message: "A message"
            }
        }
        var symbol: String {
            switch self {
            case .photo: "camera.fill"
            case .doodle: "scribble.variable"
            case .message: "envelope.fill"
            }
        }
    }
    enum Status { case unlocked, pending, completed }

    let id: UUID
    let source: Source
    let threshold: Int
    let unlockedAt: Date
    let kind: Kind?
    let title: String?
    let message: String?
    let imagePath: String?
    let completedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, source, threshold, kind, title, message
        case unlockedAt = "unlocked_at"
        case imagePath = "image_path"
        case completedAt = "completed_at"
    }

    var status: Status {
        if completedAt != nil { return .completed }
        return kind == nil ? .unlocked : .pending
    }

    /// What earned it, e.g. "1,000 hearts" or "Bloom".
    var milestone: String { Self.milestone(source, threshold) }

    static func milestone(_ source: Source, _ threshold: Int) -> String {
        switch source {
        case .hearts: "\(threshold.formatted()) hearts"
        case .stage: Stage(rawValue: threshold)?.title ?? "Evolution"
        }
    }
}

struct FeedEvent: Codable, Identifiable, Equatable {
    let id: Int
    let actorId: UUID?
    let recipient: Role?
    let kind: String
    let title: String
    let body: String?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, recipient, kind, title, body
        case actorId = "actor_id"
        case createdAt = "created_at"
    }

    var symbol: String {
        switch kind {
        case "task_done": "checkmark.seal.fill"
        case "heart", "love": "heart.fill"
        case "level_up": "arrow.up.circle.fill"
        case "evolution": "sparkles"
        case "touch_up": "paintbrush.fill"
        case "note": "text.bubble.fill"
        case "surprise", "surprise_awarded", "reward_removed": "gift.fill"
        case "redeemed", "honored": "ticket.fill"
        case "gift_unlocked", "gift_given": "gift.fill"
        // Diary entries from before time together became a regular chore.
        case "together_done", "together_waiting", "new_together": "figure.2"
        case "need_low": "drop.fill"
        case "happiness": "camera.macro"
        case "streak_risk": "flame.fill"
        case "chore_changed": "pencil"
        default: "leaf.fill"
        }
    }
}

// Rows the app writes directly (chores and special tasks; everything else goes through functions).

struct NewChore: Encodable {
    let householdId: UUID
    var title: String
    var category: NeedKind
    var points: Int
    var recurrence: Recurrence
    var weekdays: [Int]
    var dueDate: String?
    var dueTime: String

    enum CodingKeys: String, CodingKey {
        case title, category, points, recurrence, weekdays
        case householdId = "household_id"
        case dueDate = "due_date"
        case dueTime = "due_time"
    }
}

struct NewTask: Encodable {
    let householdId: UUID
    let kind: TaskKind
    let title: String
    let category: NeedKind
    let points: Int
    let dueDay: String
    let dueAt: Date

    enum CodingKeys: String, CodingKey {
        case kind, title, category, points
        case householdId = "household_id"
        case dueDay = "due_day"
        case dueAt = "due_at"
    }
}

/// What the editor may change on a special task that is still open.
struct TaskChanges: Encodable {
    let title: String
    let category: NeedKind
    let points: Int
    let dueDay: String
    let dueAt: Date

    enum CodingKeys: String, CodingKey {
        case title, category, points
        case dueDay = "due_day"
        case dueAt = "due_at"
    }
}
