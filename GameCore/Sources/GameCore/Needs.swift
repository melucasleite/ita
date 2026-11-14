import Foundation

/// The five things Ita needs. Each maps to a chore category.
/// The decay durations here must match `private.need_decay_days` in the database.
public enum NeedKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case cozy, fed, fresh, garden, together

    public var id: String { rawValue }

    /// Days for a full bar to drain to empty.
    public var decayDays: Double {
        switch self {
        case .cozy: 3
        case .fed: 1.5
        case .fresh: 3
        case .garden: 7
        case .together: 4
        }
    }

    public var title: String {
        switch self {
        case .cozy: "Cozy"
        case .fed: "Fed"
        case .fresh: "Fresh"
        case .garden: "Garden"
        case .together: "Together"
        }
    }

    public var hint: String {
        switch self {
        case .cozy: "Cleaning and tidying"
        case .fed: "Cooking, dishes, groceries"
        case .fresh: "Laundry, trash, bathroom"
        case .garden: "Repairs, errands, plants"
        case .together: "Quality time, the two of you"
        }
    }
}

/// Need values (0...100) as stored at `updatedAt`. Values drain linearly over time.
public struct Needs: Equatable, Sendable {
    public var values: [NeedKind: Double]
    public var updatedAt: Date

    public init(values: [NeedKind: Double], updatedAt: Date) {
        self.values = values
        self.updatedAt = updatedAt
    }

    public static func decayed(_ value: Double, kind: NeedKind, elapsed: TimeInterval) -> Double {
        let drained = 100 * max(0, elapsed) / (kind.decayDays * 86_400)
        return min(100, max(0, value - drained))
    }

    public func value(_ kind: NeedKind, at date: Date) -> Double {
        Self.decayed(values[kind] ?? 0, kind: kind, elapsed: date.timeIntervalSince(updatedAt))
    }

    public func current(at date: Date) -> [NeedKind: Double] {
        Dictionary(uniqueKeysWithValues: NeedKind.allCases.map { ($0, value($0, at: date)) })
    }

    /// The need most in want of attention right now.
    public func lowest(at date: Date) -> (kind: NeedKind, value: Double) {
        NeedKind.allCases
            .map { (kind: $0, value: value($0, at: date)) }
            .min { $0.value < $1.value }!
    }

    /// Average of all needs, 0...100.
    public func moodScore(at date: Date) -> Double {
        let now = current(at: date)
        return now.values.reduce(0, +) / Double(NeedKind.allCases.count)
    }
}

/// How much a need fills when a task worth `points` is completed.
/// Must match `private.need_fill` in the database.
public func needFill(points: Int) -> Double {
    Double(min(60, 10 + 2 * max(0, points)))
}

public enum Mood: String, Sendable, CaseIterable {
    case radiant, happy, okay, sleepy

    public init(score: Double) {
        switch score {
        case 75...: self = .radiant
        case 50..<75: self = .happy
        case 25..<50: self = .okay
        default: self = .sleepy
        }
    }

    public var weather: Weather {
        switch self {
        case .radiant, .happy: .sunny
        case .okay: .cloudy
        case .sleepy: .drizzle
        }
    }

    public var line: String {
        switch self {
        case .radiant: "Ita is glowing today!"
        case .happy: "Ita is humming a little tune."
        case .okay: "Ita could use a little care."
        case .sleepy: "Ita is feeling sleepy…"
        }
    }
}

/// The farm never gets worse than a gentle drizzle.
public enum Weather: String, Sendable {
    case sunny, cloudy, drizzle
}

public enum DayPhase: String, Sendable {
    case morning, day, evening, night

    public init(hour: Int) {
        switch hour {
        case 5..<9: self = .morning
        case 9..<17: self = .day
        case 17..<21: self = .evening
        default: self = .night
        }
    }
}

public enum Season: String, Sendable {
    case spring, summer, autumn, winter

    /// Northern-hemisphere seasons by month (1...12).
    public init(month: Int) {
        switch month {
        case 3...5: self = .spring
        case 6...8: self = .summer
        case 9...11: self = .autumn
        default: self = .winter
        }
    }
}
