import Foundation
import Testing

@testable import GameCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Monday 2026-11-09 plus `offset` days, at noon UTC.
private func day(_ offset: Int) -> Date {
    let monday = utc.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 12))!
    return utc.date(byAdding: .day, value: offset, to: monday)!
}

@Suite struct NeedsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func fullBarDrainsOverItsDecayPeriod() {
        for kind in NeedKind.allCases {
            let needs = Needs(values: [kind: 100], updatedAt: start)
            let half = start.addingTimeInterval(kind.decayDays * 86_400 / 2)
            let end = start.addingTimeInterval(kind.decayDays * 86_400)
            #expect(abs(needs.value(kind, at: half) - 50) < 0.001)
            #expect(needs.value(kind, at: end) == 0)
        }
    }

    @Test func valuesStayInRange() {
        let needs = Needs(values: [.fed: 40], updatedAt: start)
        #expect(needs.value(.fed, at: start.addingTimeInterval(30 * 86_400)) == 0)
        // A clock that runs backwards must not overfill the bar.
        #expect(needs.value(.fed, at: start.addingTimeInterval(-86_400)) == 40)
        #expect(needs.value(.cozy, at: start) == 0)
    }

    @Test func lowestAndMood() {
        let needs = Needs(
            values: [.cozy: 80, .fed: 20, .fresh: 60, .garden: 100, .together: 40],
            updatedAt: start)
        #expect(needs.lowest(at: start).kind == .fed)
        #expect(needs.moodScore(at: start) == 60)
        #expect(Mood(score: 60) == .happy)
    }

    @Test func moodBandsAndWeather() {
        #expect(Mood(score: 100) == .radiant)
        #expect(Mood(score: 75) == .radiant)
        #expect(Mood(score: 74.9) == .happy)
        #expect(Mood(score: 49.9) == .okay)
        #expect(Mood(score: 0) == .sleepy)
        #expect(Mood.sleepy.weather == .drizzle)
        #expect(Mood.radiant.weather == .sunny)
    }

    @Test func needFillScalesWithPointsAndCaps() {
        #expect(needFill(points: 5) == 20)
        #expect(needFill(points: 10) == 30)
        #expect(needFill(points: 100) == 60)
        #expect(needFill(points: -3) == 10)
    }

    @Test func clockAndCalendar() {
        #expect(DayPhase(hour: 6) == .morning)
        #expect(DayPhase(hour: 12) == .day)
        #expect(DayPhase(hour: 19) == .evening)
        #expect(DayPhase(hour: 2) == .night)
        #expect(Season(month: 11) == .autumn)
        #expect(Season(month: 1) == .winter)
    }
}

@Suite struct LevelingTests {
    @Test func levelThresholds() {
        #expect(Leveling.level(forXP: 0) == 1)
        #expect(Leveling.level(forXP: 49) == 1)
        #expect(Leveling.level(forXP: 50) == 2)
        #expect(Leveling.level(forXP: 124) == 2)
        #expect(Leveling.level(forXP: 125) == 3)
        #expect(Leveling.totalXP(toReach: 30) == 11_600)
        #expect(Leveling.level(forXP: 11_599) == 29)
        #expect(Leveling.level(forXP: 11_600) == 30)
        #expect(Leveling.level(forXP: 1_000_000) == 30)
    }

    @Test func progressWithinLevel() {
        #expect(Leveling.progress(forXP: 0) == 0)
        #expect(Leveling.progress(forXP: 25) == 0.5)
        #expect(Leveling.progress(forXP: 50) == 0)
        #expect(Leveling.progress(forXP: 999_999) == 1)
    }

    @Test func stagesNeedBothSpecialsAndLevel() {
        #expect(Stage.stage(specialsDone: 0, level: 1) == .sprout)
        #expect(Stage.stage(specialsDone: 3, level: 3) == .sprout)
        #expect(Stage.stage(specialsDone: 2, level: 30) == .sprout)
        #expect(Stage.stage(specialsDone: 3, level: 4) == .bloom)
        #expect(Stage.stage(specialsDone: 8, level: 9) == .farmGirl)
        #expect(Stage.stage(specialsDone: 15, level: 16) == .harvestQueen)
        #expect(Stage.stage(specialsDone: 25, level: 24) == .golden)
        #expect(Stage.stage(specialsDone: 99, level: 10) == .farmGirl)
        #expect(Stage.golden.next == nil)
    }

    @Test func unlocksFollowLevel() {
        #expect(Unlock.unlocked(atLevel: 1).isEmpty)
        #expect(Unlock.unlocked(atLevel: 5).map(\.id) == ["bow_red", "flowerbed", "dress_sun", "chicken"])
        #expect(Unlock.next(afterLevel: 5)?.id == "daisy_pin")
        #expect(Unlock.next(afterLevel: 30) == nil)
        #expect(Set(Unlock.catalog.map(\.id)).count == Unlock.catalog.count)
    }
}

@Suite struct StreakTests {
    @Test func consecutiveDaysBuild() {
        var streak = Streak()
        for offset in 0..<5 { streak = streak.completing(on: day(offset), calendar: utc) }
        #expect(streak.count == 5)
        // Doing more on the same day changes nothing.
        #expect(streak.completing(on: day(4), calendar: utc) == streak)
    }

    @Test func oneMissedDayIsForgivenOncePerWeek() {
        var streak = Streak()
        streak = streak.completing(on: day(0), calendar: utc)  // Mon
        streak = streak.completing(on: day(2), calendar: utc)  // Wed, Tue missed
        #expect(streak.count == 2)
        streak = streak.completing(on: day(4), calendar: utc)  // Fri, Thu missed, rainy day spent
        #expect(streak.count == 1)
    }

    @Test func rainyDayComesBackNextWeek() {
        var streak = Streak()
        streak = streak.completing(on: day(0), calendar: utc)
        streak = streak.completing(on: day(2), calendar: utc)
        for offset in 3...7 { streak = streak.completing(on: day(offset), calendar: utc) }
        #expect(streak.count == 7)
        streak = streak.completing(on: day(9), calendar: utc)  // next week's Wed, Tue missed
        #expect(streak.count == 8)
    }

    @Test func twoMissedDaysBreakIt() {
        var streak = Streak()
        streak = streak.completing(on: day(0), calendar: utc)
        streak = streak.completing(on: day(3), calendar: utc)
        #expect(streak.count == 1)
    }

    @Test func statusForDisplay() {
        let streak = Streak().completing(on: day(0), calendar: utc)
        #expect(streak.status(on: day(0), calendar: utc) == .safe)
        #expect(streak.status(on: day(1), calendar: utc) == .atRisk)
        #expect(streak.status(on: day(2), calendar: utc) == .rainyDay)
        #expect(streak.status(on: day(3), calendar: utc) == .broken)
        #expect(streak.displayCount(on: day(3), calendar: utc) == 0)
        #expect(streak.displayCount(on: day(1), calendar: utc) == 1)
        #expect(Streak().status(on: day(0), calendar: utc) == .broken)
    }
}
