import GameCore
import SwiftUI
import WidgetKit

struct MikaEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

/// Needs drain on their own, so the timeline is worked out ahead of time:
/// Ita gets visibly sleepier on the home screen even if the app is never opened.
struct MikaProvider: TimelineProvider {
    func placeholder(in context: Context) -> MikaEntry {
        MikaEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (MikaEntry) -> Void) {
        completion(MikaEntry(date: .now, snapshot: context.isPreview ? .preview : WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MikaEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let entries = (0..<24).map { hour in
            MikaEntry(date: Date.now.addingTimeInterval(Double(hour) * 3600), snapshot: snapshot)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private enum Tint {
    static let paper = Color(red: 0.96, green: 0.91, blue: 0.76)
    static let ink = Color(red: 0.29, green: 0.18, blue: 0.14)
    static let inkSoft = Color(red: 0.54, green: 0.42, blue: 0.33)
    static let empty = Color(red: 0.89, green: 0.82, blue: 0.66)
    static let heart = Color(red: 0.89, green: 0.34, blue: 0.48)

    static func need(_ kind: NeedKind) -> Color {
        switch kind {
        case .cozy: Color(red: 0.95, green: 0.71, blue: 0.24)
        case .fed: Color(red: 0.91, green: 0.52, blue: 0.23)
        case .fresh: Color(red: 0.43, green: 0.72, blue: 0.89)
        case .garden: Color(red: 0.37, green: 0.63, blue: 0.29)
        case .together: heart
        }
    }
}

private func pixel(_ size: CGFloat, bold: Bool = false) -> Font {
    .custom("Jersey15-Regular", size: size * (bold ? 1.4 : 1.25))
}

private struct Bar: View {
    let value: Double
    let color: Color

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<8, id: \.self) { index in
                Rectangle().fill(Double(index) < (value / 100 * 8).rounded() ? color : Tint.empty)
            }
        }
        .frame(height: 7)
        .padding(1)
        .background(Tint.ink)
    }
}

private struct Sprite: View {
    var body: some View {
        // The app saves Ita's current look; before it has, fall back to the plain sprite.
        let saved = WidgetSnapshot.spriteURL.flatMap { UIImage(contentsOfFile: $0.path) }
        Image(uiImage: saved ?? UIImage(named: "mika_stage0") ?? UIImage())
            .interpolation(.none)
            .resizable()
            .scaledToFit()
    }
}

struct MikaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MikaEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let needs = snapshot.needValues
            let mood = Mood(score: needs.moodScore(at: entry.date))
            let lowest = needs.lowest(at: entry.date)
            switch family {
            case .accessoryCircular:
                Gauge(value: needs.moodScore(at: entry.date), in: 0...100) {
                    Image(systemName: "heart.fill")
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .accessibilityLabel("\(snapshot.name)'s mood")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(short(mood, snapshot.name)).font(.headline).widgetAccentable()
                    Text("\(lowest.kind.title) \(Int(lowest.value))%")
                    if snapshot.openTasks > 0 { Text("\(snapshot.openTasks) to do today") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                HStack(spacing: 12) {
                    VStack(spacing: 2) {
                        Sprite()
                        Text(short(mood, snapshot.name)).font(pixel(13, bold: true))
                    }
                    .frame(maxWidth: 110)
                    VStack(spacing: 5) {
                        ForEach(NeedKind.allCases) { kind in
                            HStack(spacing: 6) {
                                Text(kind.title).font(pixel(12)).frame(width: 56, alignment: .leading)
                                Bar(value: needs.value(kind, at: entry.date), color: Tint.need(kind))
                            }
                        }
                    }
                }
                .foregroundStyle(Tint.ink)
            default:
                VStack(spacing: 3) {
                    Sprite()
                    Text(short(mood, snapshot.name)).font(pixel(13, bold: true))
                    HStack(spacing: 5) {
                        Text(lowest.kind.title).font(pixel(11))
                        Bar(value: lowest.value, color: Tint.need(lowest.kind))
                    }
                }
                .foregroundStyle(Tint.ink)
            }
        } else {
            Text("Open the app to wake Ita up")
                .font(pixel(13))
                .multilineTextAlignment(.center)
                .foregroundStyle(Tint.ink)
        }
    }

    private func short(_ mood: Mood, _ name: String) -> String {
        switch mood {
        case .radiant: "\(name) is glowing"
        case .happy: "\(name) is happy"
        case .okay: "\(name) needs care"
        case .sleepy: "\(name) is sleepy"
        }
    }
}

@main
struct MikaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MikaWidget", provider: MikaProvider()) { entry in
            MikaWidgetView(entry: entry)
                .containerBackground(Tint.paper, for: .widget)
        }
        .configurationDisplayName("Ita")
        .description("See how Ita is feeling, and what she needs most.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}
