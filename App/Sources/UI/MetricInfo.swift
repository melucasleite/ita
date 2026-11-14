import GameCore
import SwiftUI

/// The explanation shown when someone taps a number or a bar on the farm.
/// Each one says what the thing is, what moves it, and what its two ends mean,
/// worded for whoever is holding the phone.
struct MetricInfo: Equatable {
    let title: String
    let lines: [String]

    static func hearts(_ count: Int, role: Role, partner: String) -> MetricInfo {
        MetricInfo(
            title: "Hearts: \(count)",
            lines: role == .caretaker
                ? [
                    "You earn hearts for every finished chore, special task and time together.",
                    "Spend them in Rewards. Spending hearts never lowers Ita's level.",
                    "\(partner.capitalized) can add bonus hearts for a job well done.",
                ]
                : [
                    "\(partner.capitalized) earns hearts for every finished chore, special task and time together.",
                    "They are spent on the rewards you offer, at the prices you set.",
                    "Tap the heart on a finished chore to add a bonus.",
                ])
    }

    static func streak(_ streak: Streak, now: Date, role: Role, partner: String) -> MetricInfo {
        let who = role == .caretaker ? "you" : partner
        let today: String
        switch streak.status(on: now) {
        case .safe: today = "Today is covered."
        case .atRisk: today = "Nothing done yet today. One small thing keeps it going."
        case .rainyDay: today = "Yesterday was missed, but this week's rainy day can still save it today."
        case .broken: today = "It starts again with the next thing that gets done."
        }
        return MetricInfo(
            title: "Streak: \(streak.displayCount(on: now)) days",
            lines: [
                "Days in a row on which \(who) finished at least one thing.",
                "One missed day a week is forgiven: that is the rainy day. A second miss starts it again at 1.",
                today,
            ])
    }

    static func level(_ farm: FarmState) -> MetricInfo {
        var lines = [
            "Every heart earned is also 1 XP. XP is never spent, so the level only goes up.",
            "Each level unlocks something new for \(farm.name) or the farm.",
        ]
        if farm.level < Leveling.maxLevel {
            let toGo = Leveling.totalXP(toReach: farm.level + 1) - farm.xp
            lines.append("\(toGo) more XP to level \(farm.level + 1).")
        } else {
            lines.append("This is the highest level.")
        }
        return MetricInfo(title: "Level \(farm.level)", lines: lines)
    }

    static func need(_ kind: NeedKind, value: Double, farm: FarmState, role: Role, partner: String) -> MetricInfo {
        let days = kind.decayDays == 1.5 ? "a day and a half" : "\(Int(kind.decayDays)) days"
        let fill: String
        if kind == .together {
            fill = "It only fills when you both tap \u{201C}We did it\u{201D} on a time-together quest."
        } else if role == .caretaker {
            fill = "Fill it by finishing chores like: \(kind.hint.lowercased()). Bigger chores fill more."
        } else {
            fill = "\(partner.capitalized) fills it by finishing chores like: \(kind.hint.lowercased()). No chores of this kind means no way to fill it."
        }
        return MetricInfo(
            title: "\(kind.title): \(Int(value))%",
            lines: [
                fill,
                "Full: \(farm.name) \(full(kind)). Empty: \(farm.name) \(empty(kind)).",
                "Left alone, a full bar drains to empty in about \(days).",
            ])
    }

    private static func full(_ kind: NeedKind) -> String {
        switch kind {
        case .cozy: "is snug in a tidy home"
        case .fed: "is well fed and content"
        case .fresh: "has clean clothes and a fresh house"
        case .garden: "has a farm in good repair"
        case .together: "feels loved and close to you both"
        }
    }

    private static func empty(_ kind: NeedKind) -> String {
        switch kind {
        case .cozy: "keeps tripping over things"
        case .fed: "has a rumbling tummy"
        case .fresh: "is out of clean socks"
        case .garden: "watches the garden grow wild"
        case .together: "misses you two spending time together"
        }
    }

    static func health(_ farm: FarmState, role: Role, partner: String) -> MetricInfo {
        MetricInfo(
            title: "Health: \(farm.health)%",
            lines: [
                "The share of chores from the last two weeks that were finished on their day.",
                "100% means nothing was missed. 0% means everything was.",
                "A missed chore is never shown as overdue. It just lowers this number, which recovers as good days go by.",
                role == .caretaker
                    ? "Steady beats heroic: a few chores every day does more than one big clean-up."
                    : "It rewards \(partner) for being steady rather than for one big clean-up.",
            ])
    }

    static func mood(_ mood: Mood, score: Double, name: String) -> MetricInfo {
        MetricInfo(
            title: "Mood: \(Int(score))%",
            lines: [
                "\(name)'s mood is the average of the five needs.",
                "75 and up she glows, 50 and up she is happy, 25 and up she needs a little care, below that she gets sleepy and it drizzles.",
                "That is as bad as it gets. \(name) never gets sick and never leaves.",
            ])
    }

    /// Shown to the caretaker. (The keeper's tap opens the sheet where she sets it.)
    static func happiness(_ happiness: Happiness?, note: String?, partner: String) -> MetricInfo {
        let name = partner.capitalized
        return MetricInfo(
            title: happiness.map { "\(name) is \($0.phrase)" } ?? "\(name)'s happiness",
            lines: (note.map { ["\u{201C}\($0)\u{201D}"] } ?? []) + [
                "\(name) sets this by hand, from 1 flower (a hard day) to 5 (over the moon). Nothing in the game works it out.",
                "It is the one thing on the farm that chores cannot fill. Ask, listen, send love.",
                happiness == nil
                    ? "Nothing has been said yet. Your phone will tell you when something is."
                    : "Your phone tells you when it changes.",
            ])
    }

    static func growth(_ farm: FarmState) -> MetricInfo {
        var lines = [
            "\(farm.name) has five forms: Sprout, Bloom, Farm Girl, Harvest Queen and Golden \(farm.name).",
            "With each one she grows more glamorous, and the farm is rebuilt grander around her.",
        ]
        if let next = farm.stageValue.next {
            let need = next.requirement
            lines.append(
                "She becomes \(next.title) after \(need.specials) special tasks (\(farm.specialsDone) done) once she is level \(need.level) (now \(farm.level)).")
        } else {
            lines.append("She has reached her final form.")
        }
        lines.append("Only special tasks count toward evolving, and each evolution comes with one free reward wish.")
        return MetricInfo(title: "\(farm.name) the \(farm.stageValue.title)", lines: lines)
    }
}

/// Makes a view tappable to show its explanation in a small popover.
private struct Explained: ViewModifier {
    let info: MetricInfo
    @State private var showing = false

    func body(content: Content) -> some View {
        Button {
            Haptic.tap()
            showing = true
        } label: {
            content.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains what this means")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.title).font(.pixel(20, bold: true))
                ForEach(info.lines, id: \.self) { line in
                    Text(line).font(.pixel(15)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Palette.ink)
            .padding(16)
            .frame(width: 290, alignment: .leading)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Palette.panel)
        }
    }
}

extension View {
    func explained(_ info: MetricInfo) -> some View {
        modifier(Explained(info: info))
    }
}
