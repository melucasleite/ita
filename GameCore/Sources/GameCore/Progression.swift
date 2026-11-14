import Foundation

/// XP and levels. Must match `public.level_for_xp` in the database.
public enum Leveling {
    public static let maxLevel = 30

    /// XP needed to go from `level` to `level + 1`.
    public static func xpToAdvance(from level: Int) -> Int {
        50 + 25 * (level - 1)
    }

    /// Total XP needed to reach `level` from nothing.
    public static func totalXP(toReach level: Int) -> Int {
        guard level > 1 else { return 0 }
        return (1..<level).reduce(0) { $0 + xpToAdvance(from: $1) }
    }

    public static func level(forXP xp: Int) -> Int {
        var level = 1
        while level < maxLevel, xp >= totalXP(toReach: level + 1) {
            level += 1
        }
        return level
    }

    /// Progress through the current level, 0...1. Full at max level.
    public static func progress(forXP xp: Int) -> Double {
        let level = level(forXP: xp)
        guard level < maxLevel else { return 1 }
        let base = totalXP(toReach: level)
        return Double(xp - base) / Double(xpToAdvance(from: level))
    }
}

/// Ita's evolution stages. Only special tasks (plus a level gate) trigger them.
/// Must match `public.stage_for` in the database.
public enum Stage: Int, CaseIterable, Codable, Sendable, Comparable {
    case sprout = 0, bloom, farmGirl, harvestQueen, golden

    public var title: String {
        switch self {
        case .sprout: "Sprout"
        case .bloom: "Bloom"
        case .farmGirl: "Farm Girl"
        case .harvestQueen: "Harvest Queen"
        case .golden: "Golden Ita"
        }
    }

    /// Special tasks completed and level needed to reach this stage.
    public var requirement: (specials: Int, level: Int) {
        switch self {
        case .sprout: (0, 1)
        case .bloom: (3, 4)
        case .farmGirl: (8, 9)
        case .harvestQueen: (15, 16)
        case .golden: (25, 24)
        }
    }

    public var next: Stage? { Stage(rawValue: rawValue + 1) }

    public static func stage(specialsDone: Int, level: Int) -> Stage {
        allCases.last { specialsDone >= $0.requirement.specials && level >= $0.requirement.level }
            ?? .sprout
    }

    public static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Daily streak with one free "rainy day" per week, so a single miss doesn't wipe it.
/// The database advances the streak when a task is completed; this mirrors that rule
/// and works out what to show when nothing has been done yet today.
public struct Streak: Equatable, Sendable {
    public var count: Int
    public var lastDay: Date?
    /// Start of the week in which the rainy day was last used.
    public var rainyWeek: Date?

    public init(count: Int = 0, lastDay: Date? = nil, rainyWeek: Date? = nil) {
        self.count = count
        self.lastDay = lastDay
        self.rainyWeek = rainyWeek
    }

    static func weekStart(of day: Date, calendar: Calendar) -> Date {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.dateInterval(of: .weekOfYear, for: day)!.start
    }

    static func gap(from: Date, to: Date, calendar: Calendar) -> Int {
        calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)
        ).day ?? 0
    }

    func rainyAvailable(on day: Date, calendar: Calendar) -> Bool {
        rainyWeek != Self.weekStart(of: day, calendar: calendar)
    }

    /// The streak after completing something on `day`.
    public func completing(on day: Date, calendar: Calendar = .current) -> Streak {
        let today = calendar.startOfDay(for: day)
        guard let lastDay else { return Streak(count: 1, lastDay: today, rainyWeek: rainyWeek) }
        switch Self.gap(from: lastDay, to: today, calendar: calendar) {
        case ...0:
            return self
        case 1:
            return Streak(count: count + 1, lastDay: today, rainyWeek: rainyWeek)
        case 2 where rainyAvailable(on: today, calendar: calendar):
            return Streak(
                count: count + 1, lastDay: today,
                rainyWeek: Self.weekStart(of: today, calendar: calendar))
        default:
            return Streak(count: 1, lastDay: today, rainyWeek: rainyWeek)
        }
    }

    public enum Status: Equatable, Sendable {
        /// Something was done today.
        case safe
        /// Nothing yet today; do something to keep it.
        case atRisk
        /// Yesterday was missed, but the weekly rainy day can still save it today.
        case rainyDay
        case broken
    }

    public func status(on day: Date, calendar: Calendar = .current) -> Status {
        guard let lastDay, count > 0 else { return .broken }
        switch Self.gap(from: lastDay, to: day, calendar: calendar) {
        case ...0: return .safe
        case 1: return .atRisk
        case 2 where rainyAvailable(on: day, calendar: calendar): return .rainyDay
        default: return .broken
        }
    }

    /// The number to show: zero once the streak is broken.
    public func displayCount(on day: Date, calendar: Calendar = .current) -> Int {
        status(on: day, calendar: calendar) == .broken ? 0 : count
    }
}

/// Things that unlock as Ita levels up. Purely cosmetic.
public struct Unlock: Identifiable, Hashable, Sendable {
    public enum Slot: String, Sendable, CaseIterable {
        /// Something pinned to Ita's straw hat. One at a time.
        case charm
        /// What she wears. One at a time.
        case outfit
        /// An animal that keeps her company. One at a time.
        case companion
        /// Something built on the farm. These stay once unlocked.
        case farm

        public var title: String {
            switch self {
            case .charm: "Hat charms"
            case .outfit: "Outfits"
            case .companion: "Companions"
            case .farm: "On the farm"
            }
        }

        /// Whether items in this slot are worn one at a time (rather than always shown).
        public var isWorn: Bool { self != .farm }
    }

    public let id: String
    public let title: String
    public let slot: Slot
    public let level: Int

    public static let catalog: [Unlock] = [
        Unlock(id: "bow_red", title: "Red Bow", slot: .charm, level: 2),
        Unlock(id: "flowerbed", title: "Flower Bed", slot: .farm, level: 3),
        Unlock(id: "dress_sun", title: "Sun Dress", slot: .outfit, level: 4),
        Unlock(id: "chicken", title: "Chicken", slot: .companion, level: 5),
        Unlock(id: "daisy_pin", title: "Daisy Pin", slot: .charm, level: 6),
        Unlock(id: "veg_patch", title: "Vegetable Patch", slot: .farm, level: 7),
        Unlock(id: "overalls", title: "Farm Overalls", slot: .outfit, level: 8),
        Unlock(id: "cat", title: "Cat", slot: .companion, level: 10),
        Unlock(id: "flower_crown", title: "Flower Garland", slot: .charm, level: 12),
        Unlock(id: "apple_tree", title: "Apple Tree", slot: .farm, level: 14),
        Unlock(id: "dress_harvest", title: "Harvest Dress", slot: .outfit, level: 16),
        Unlock(id: "cow", title: "Cow", slot: .companion, level: 18),
        Unlock(id: "pond", title: "Duck Pond", slot: .farm, level: 20),
        Unlock(id: "ribbon_gold", title: "Golden Ribbon", slot: .charm, level: 22),
        Unlock(id: "dress_festival", title: "Festival Dress", slot: .outfit, level: 24),
        Unlock(id: "puppy", title: "Puppy", slot: .companion, level: 26),
        Unlock(id: "windmill", title: "Windmill", slot: .farm, level: 28),
        Unlock(id: "crown", title: "Harvest Tiara", slot: .charm, level: 30),
    ]

    public static func unlocked(atLevel level: Int) -> [Unlock] {
        catalog.filter { $0.level <= level }
    }

    public static func next(afterLevel level: Int) -> Unlock? {
        catalog.first { $0.level > level }
    }
}
