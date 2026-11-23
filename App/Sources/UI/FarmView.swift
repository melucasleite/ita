import GameCore
import SpriteKit
import SwiftUI

struct FarmView: View {
    @Environment(AppModel.self) private var model
    @State private var scene = FarmScene()
    @State private var now = Date.now
    @State private var banner: FeedEvent?
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case love, surprise, wardrobe, happiness
        var id: String { rawValue }
    }

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var needs: Needs? { model.farm?.needs }
    private var mood: Mood { Mood(score: needs?.moodScore(at: now) ?? 60) }

    private var look: FarmScene.Look {
        FarmScene.Look(
            mood: mood,
            phase: DayPhase(hour: Calendar.current.component(.hour, from: now)),
            season: Season(month: Calendar.current.component(.month, from: now)),
            stage: model.farm?.stageValue ?? .sprout,
            level: model.farm?.level ?? 1,
            equipped: model.farm?.equipped ?? [:])
    }

    var body: some View {
        GeometryReader { proxy in
            // On a wide screen, such as an unfolded iPhone Duo, the farm sits beside the panels.
            let wide = proxy.size.width >= 640 && proxy.size.width > proxy.size.height
            if wide {
                // Both columns run the full height: the farm grows to fill its side, and the
                // panels stretch to fill theirs (tightening up first, then scrolling, if
                // there is more than fits).
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 14) {
                        header
                        farm(fill: true)
                    }
                    .frame(width: proxy.size.width * 0.55)
                    ViewThatFits(in: .vertical) {
                        panels(stretch: true)
                        panels(stretch: true, compact: true)
                        ScrollView {
                            panels(stretch: false)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
                .padding(16)
                // Run down past the home indicator's margin; the padding still clears it.
                .ignoresSafeArea(.container, edges: .bottom)
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        farm(fill: false)
                        panels(stretch: false)
                    }
                    .padding(16)
                    .readableColumn(560)
                }
            }
        }
        .farmPage()
        .onAppear {
            now = .now
            scene.apply(look)
            cheerIfNeeded()
        }
        .onReceive(clock) { now = $0 }
        .onChange(of: look) { _, new in scene.apply(new) }
        .onChange(of: model.pendingCheer) { cheerIfNeeded() }
        .onChange(of: model.celebration) { _, event in
            guard let event else { return }
            banner = event
            if AppModel.quietKinds.contains(event.kind) {
                Haptic.tap()
            } else {
                scene.celebrate()
                Haptic.success()
                if event.kind != "evolution" {
                    Sound.shared.play(event.kind == "level_up" ? .levelup : .heart)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(6))
                if banner == event { banner = nil }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .love: LoveSheet()
            case .surprise: SurpriseSheet()
            case .wardrobe: WardrobeView()
            case .happiness: HappinessSheet()
            }
        }
    }

    private func cheerIfNeeded() {
        guard model.pendingCheer else { return }
        model.pendingCheer = false
        scene.celebrate()
    }

    // MARK: - Pieces

    /// `stretch` lets the needs panel grow so the column fills the height it is given.
    /// `compact` closes the gaps and drops the hint line, for a column that is a little short.
    private func panels(stretch: Bool, compact: Bool = false) -> some View {
        VStack(spacing: compact ? 10 : 14) {
            if model.partner == nil, let household = model.household {
                invite(household)
            }
            if let farm = model.farm {
                happinessPanel(farm, compact: compact)
                needsPanel(farm, stretch: stretch, compact: compact)
                growthPanel(farm, compact: compact)
            }
            actions
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Chip(symbol: "heart.fill", text: "\(model.hearts)", color: Palette.heart)
                .explained(.hearts(model.hearts, role: model.role, partner: model.partnerName))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(model.hearts) hearts")
                .accessibilityIdentifier("hearts")
            if let farm = model.farm {
                let streak = farm.streakValue
                Chip(
                    symbol: streak.status(on: now) == .rainyDay ? "cloud.rain.fill" : "flame.fill",
                    text: "\(streak.displayCount(on: now))",
                    color: streak.status(on: now) == .safe ? Palette.sun : Palette.inkSoft
                )
                .explained(.streak(streak, now: now, role: model.role, partner: model.partnerName))
                Spacer()
                Chip(symbol: "star.fill", text: "Lv \(farm.level)", color: Palette.sun)
                    .explained(.level(farm))
            }
        }
    }

    /// The farm is square in a column. When it fills a tall space instead, the scene
    /// keeps its scale and trims a little off its left and right edges.
    private func farm(fill: Bool) -> some View {
        let view = SpriteView(scene: scene, options: [.ignoresSiblingOrder])
        return Group {
            if fill { view } else { view.aspectRatio(1, contentMode: .fit) }
        }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 4))
            .overlay(alignment: .top) {
                Group {
                    if let banner {
                        VStack(spacing: 2) {
                            Text(banner.title).font(.pixel(16, bold: true))
                            if let body = banner.body { Text(body).font(.pixel(14)) }
                        }
                        .multilineTextAlignment(.center)
                        .pixelPanel(padding: 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        Text(model.farm == nil ? "…" : mood.line.replacingOccurrences(of: "Ita", with: model.farm?.name ?? "Ita"))
                            .font(.pixel(15, bold: true))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Palette.panel.opacity(0.92), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2))
                            .explained(
                                .mood(mood, score: needs?.moodScore(at: now) ?? 0, name: model.farm?.name ?? "Ita"))
                    }
                }
                .padding(10)
                .animation(.snappy, value: banner)
            }
            .onAppear {
                scene.onPet = {
                    Haptic.tap()
                    Sound.shared.play(.pet)
                }
            }
    }

    private func invite(_ household: Household) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Invite your partner").font(.pixel(18, bold: true))
            Text("They sign up on their phone and enter this code:")
                .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
            Text(household.inviteCode)
                .font(.pixel(30))
                .kerning(4)
                .textSelection(.enabled)
        }
        .pixelPanel(fill: Color(hex: 0xFFE9B8))
    }

    /// How the keeper says she is feeling. She taps it to change it; the caretaker
    /// taps it to read what it is.
    @ViewBuilder
    private func happinessPanel(_ farm: FarmState, compact: Bool = false) -> some View {
        let happiness = farm.happiness
        let owner = model.isKeeper ? "My" : "\(model.partnerName.capitalized)'s"
        let state = happiness?.title ?? (model.isKeeper ? "Tap to set" : "Not said yet")
        let panel = VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(owner) happiness").font(.pixel(16, bold: true))
                Spacer()
                if let at = farm.keeperHappinessAt {
                    Text(at > now.addingTimeInterval(-90) ? "just now" : at.formatted(.relative(presentation: .named)))
                        .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                }
            }
            HStack(spacing: 10) {
                FlowerRow(level: happiness?.rawValue ?? 0)
                Text(state)
                    .font(.pixel(16, bold: true))
                    .foregroundStyle(happiness == nil ? Palette.inkSoft : Palette.ink)
                Spacer(minLength: 0)
                if model.isKeeper {
                    Image(systemName: "pencil").foregroundStyle(Palette.inkSoft)
                }
            }
            if let note = farm.keeperHappinessNote {
                Text("\u{201C}\(note)\u{201D}")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pixelPanel(padding: compact ? 9 : 14)
        let label = [owner + " happiness", state, farm.keeperHappinessNote].compactMap { $0 }.joined(separator: ", ")

        if model.isKeeper {
            Button {
                Haptic.tap()
                sheet = .happiness
            } label: {
                panel.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityHint("Changes how you say you are feeling")
            .accessibilityIdentifier("happiness")
        } else {
            panel
                .explained(.happiness(happiness, note: farm.keeperHappinessNote, partner: model.partnerName))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(label)
                .accessibilityIdentifier("happiness")
        }
    }

    private func needsPanel(_ farm: FarmState, stretch: Bool, compact: Bool = false) -> some View {
        VStack(spacing: compact ? 6 : 9) {
            ForEach(NeedKind.allCases) { kind in
                let value = farm.needs.value(kind, at: now)
                HStack(spacing: 8) {
                    Image(systemName: kind.symbol)
                        .foregroundStyle(kind.color)
                        .frame(width: 22)
                    Text(kind.title).font(.pixel(16, bold: true)).frame(width: 78, alignment: .leading)
                    BlockBar(value: value / 100, color: value < 25 ? Palette.inkSoft : kind.color)
                }
                .frame(maxHeight: stretch ? .infinity : nil)
                .explained(.need(kind, value: value, farm: farm, role: model.role, partner: model.partnerName))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(kind.title), \(Int(value)) percent")
            }
            Divider().overlay(Palette.ink.opacity(0.3))
            HStack {
                Image(systemName: "cross.case.fill").foregroundStyle(Palette.heart)
                Text("Health").font(.pixel(16, bold: true))
                Spacer()
                Text("\(farm.health)%").font(.pixel(16, bold: true)).monospacedDigit()
                Text("on time, last 2 weeks").font(.pixel(13)).foregroundStyle(Palette.inkSoft)
            }
            .explained(.health(farm, role: model.role, partner: model.partnerName))
            if !compact {
                Text("Tap anything to see what it means.")
                    .font(.pixel(12)).foregroundStyle(Palette.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .frame(maxHeight: stretch ? .infinity : nil)
        .pixelPanel(padding: compact ? 9 : 14)
    }

    private func growthPanel(_ farm: FarmState, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(farm.name) the \(farm.stageValue.title)").font(.pixel(18, bold: true))
                Spacer()
                Text("Level \(farm.level)").font(.pixel(15)).foregroundStyle(Palette.inkSoft)
            }
            BlockBar(value: Leveling.progress(forXP: farm.xp), color: Palette.sun, blocks: 16)
            if let next = Unlock.next(afterLevel: farm.level) {
                Label("Level \(next.level) unlocks: \(next.title)", systemImage: "lock.fill")
                    .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
            }
            if let next = farm.stageValue.next {
                let need = next.requirement
                Label(
                    "Evolves into \(next.title) at \(need.specials) special tasks (\(farm.specialsDone) so far) and level \(need.level)",
                    systemImage: "sparkles"
                )
                .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
            }
        }
        .pixelPanel(padding: compact ? 9 : 14)
        .explained(.growth(farm))
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if !model.isKeeper {
                Button {
                    sheet = .surprise
                } label: {
                    Label("I did something nice", systemImage: "gift.fill")
                }
                .buttonStyle(PixelButtonStyle(fill: Palette.heart))
            }
            HStack(spacing: 10) {
                Button {
                    sheet = .love
                } label: {
                    Label("Send love", systemImage: "heart.fill")
                }
                .buttonStyle(PixelButtonStyle(fill: model.isKeeper ? Palette.heart : Palette.wood))
                Button {
                    sheet = .wardrobe
                } label: {
                    Label("Wardrobe", systemImage: "tshirt.fill")
                }
                .buttonStyle(PixelButtonStyle(fill: Palette.wood))
            }
        }
    }
}

struct LoveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Thinking of you").font(.pixel(24, bold: true))
            Text("Sends a little note to \(model.partnerName)'s phone.")
                .foregroundStyle(Palette.inkSoft)
            PixelField(title: "Say something sweet (optional)", text: $message)
            Button("Send") {
                Task {
                    if await model.sendLove(message) {
                        Haptic.success()
                        dismiss()
                    }
                }
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.heart))
            Spacer()
        }
        .padding(20)
        .farmPage()
        .presentationDetents([.medium])
    }
}

/// Five flowers, as many in bloom as the keeper is happy.
struct FlowerRow: View {
    var level: Int
    var size: CGFloat = 17

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { index in
                Image(systemName: "camera.macro")
                    .foregroundStyle(index <= level ? Palette.heart : Palette.empty)
            }
        }
        .font(.system(size: size, weight: .bold))
        .accessibilityHidden(true)
    }
}

/// Where the keeper says how she is feeling.
struct HappinessSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var choice: Happiness?
    @State private var note = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("How are you feeling?").font(.pixel(24, bold: true))
                Text("\(model.partnerName.capitalized) sees this on the farm and hears about it when it changes. It is yours to set: no chore can move it.")
                    .foregroundStyle(Palette.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Happiness.allCases.reversed()) { option in
                    Button {
                        Haptic.tap()
                        choice = option
                    } label: {
                        HStack(spacing: 12) {
                            FlowerRow(level: option.rawValue)
                            Text(option.title).font(.pixel(18, bold: true))
                            Spacer()
                            if choice == option {
                                Image(systemName: "checkmark").font(.headline)
                            }
                        }
                        .foregroundStyle(Palette.ink)
                        .pixelPanel(fill: choice == option ? Color(hex: 0xFFD9E2) : Palette.panel, padding: 11)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(choice == option ? .isSelected : [])
                }
                PixelField(title: "Why? (optional)", text: $note)
                    .onChange(of: note) { _, new in
                        if new.count > 140 { note = String(new.prefix(140)) }
                    }
                Button("Save") {
                    guard let choice else { return }
                    Task {
                        if await model.setHappiness(choice, note: note) {
                            Haptic.success()
                            dismiss()
                        }
                    }
                }
                .buttonStyle(PixelButtonStyle(fill: Palette.heart))
                .disabled(choice == nil)
            }
            .padding(20)
        }
        .farmPage()
        .presentationDetents([.large])
        .onAppear {
            choice = model.farm?.happiness
            note = model.farm?.keeperHappinessNote ?? ""
        }
    }
}

struct SurpriseSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category: NeedKind = .cozy

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("A surprise act").font(.pixel(24, bold: true))
            Text("Did something nice without being asked? Log it, and \(model.partnerName) decides what it's worth.")
                .foregroundStyle(Palette.inkSoft)
            PixelField(title: "What did you do?", text: $title)
            CategoryPicker(selection: $category)
            Button("Log it") {
                Task {
                    if await model.logSurprise(title: title, category: category) {
                        Haptic.success()
                        dismiss()
                    }
                }
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.heart))
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
        .padding(20)
        .farmPage()
        .presentationDetents([.medium, .large])
    }
}

struct CategoryPicker: View {
    @Binding var selection: NeedKind

    var body: some View {
        HStack(spacing: 8) {
            ForEach(NeedKind.allCases) { kind in
                Button {
                    selection = kind
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: kind.symbol)
                        Text(kind.title).font(.pixel(13, bold: true))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(selection == kind ? .white : Palette.ink)
                    .background(selection == kind ? kind.color : Palette.panel, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.hint)
            }
        }
    }
}

/// Dress Ita up, pick her companion, and see what has been built on the farm.
struct WardrobeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var level: Int { model.farm?.level ?? 1 }
    private var stage: Stage { model.farm?.stageValue ?? .sprout }
    private var equipped: [String: String] { model.farm?.equipped ?? [:] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    MikaView(look: .init(stage: stage, equipped: equipped))
                        .frame(height: 190)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Palette.sky.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3))

                    ForEach(Unlock.Slot.allCases, id: \.self) { slot in
                        SectionTitle(slot.title)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 10) {
                            ForEach(Unlock.catalog.filter { $0.slot == slot }) { tile($0) }
                        }
                    }
                    Text("Outfits, charms and companions can be changed by either of you, any time.")
                        .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                        .multilineTextAlignment(.center)
                        .padding(.top, 6)
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle("Wardrobe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func tile(_ unlock: Unlock) -> some View {
        let unlocked = unlock.level <= level
        let wearing = unlock.slot.isWorn && equipped[unlock.slot.rawValue] == unlock.id
        let status = !unlocked ? "Level \(unlock.level)" : !unlock.slot.isWorn ? "Built" : wearing ? "On" : "Tap to wear"
        return Button {
            Haptic.tap()
            Task { await model.equip(unlock) }
        } label: {
            VStack(spacing: 4) {
                thumbnail(unlock)
                    .frame(height: 64)
                    .opacity(unlocked ? 1 : 0.35)
                    .overlay {
                        if !unlocked {
                            Image(systemName: "lock.fill").font(.title3).foregroundStyle(Palette.ink)
                        }
                    }
                Text(unlock.title).font(.pixel(14, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                Text(status).font(.pixel(12)).foregroundStyle(wearing ? Palette.leafDark : Palette.inkSoft)
            }
            .frame(maxWidth: .infinity)
            .pixelPanel(fill: wearing ? Color(hex: 0xDFF2C8) : unlocked ? Palette.panel : Palette.empty, padding: 8)
        }
        .buttonStyle(.plain)
        .disabled(!unlocked || !unlock.slot.isWorn)
        .accessibilityLabel("\(unlock.title), \(status)")
    }

    @ViewBuilder
    private func thumbnail(_ unlock: Unlock) -> some View {
        switch unlock.slot {
        case .outfit:
            MikaView(look: .init(stage: stage, outfit: unlock.id, charm: equipped[Unlock.Slot.charm.rawValue]))
        case .charm:
            MikaView(look: .init(stage: stage, outfit: equipped[Unlock.Slot.outfit.rawValue], charm: unlock.id))
                // Zoom in on the hat, where the charm is.
                .scaleEffect(2.2, anchor: .top)
                .frame(height: 64)
                .clipped()
        case .companion, .farm:
            Image(unlock.slot == .companion ? "pet_\(unlock.id)" : "farm_\(unlock.id)")
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        }
    }
}

/// Shown on both phones when Ita evolves.
struct EvolutionCutscene: View {
    let stage: Stage
    let name: String
    let equipped: [String: String]
    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var flash = 0.0
    @State private var pulse = false

    private var before: Stage { Stage(rawValue: stage.rawValue - 1) ?? .sprout }

    var body: some View {
        ZStack {
            Color(hex: 0x2B1D3A).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(revealed ? "\(name) evolved!" : "Something is happening…")
                    .font(.pixel(28, bold: true))
                    .foregroundStyle(.white)
                // Ita in front of her farm: both change at the flash.
                Image(FarmScene.backgroundName(for: revealed ? stage : before))
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        MikaView(look: .init(stage: revealed ? stage : before, equipped: equipped, pose: revealed ? .happy : .stand))
                            .padding(.top, 70)
                            .padding(.bottom, 18)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.sun, lineWidth: 4))
                    .frame(maxHeight: 300)
                    .scaleEffect(pulse ? 1.04 : 0.96)
                    .shadow(color: Palette.sun.opacity(revealed ? 0.9 : 0.3), radius: revealed ? 40 : 14)
                if revealed {
                    Text(stage.title)
                        .font(.pixel(40))
                        .foregroundStyle(Palette.sun)
                    Text("The farm grew with her.")
                        .font(.pixel(18, bold: true))
                        .foregroundStyle(.white)
                    Text("A free evolution wish is waiting in Rewards.")
                        .font(.pixel(16))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                    Button("Hooray!") { dismiss() }
                        .buttonStyle(PixelButtonStyle(fill: Palette.heart))
                        .frame(maxWidth: 240)
                        .padding(.top, 6)
                }
            }
            .padding(24)
            Color.white.opacity(flash).ignoresSafeArea().allowsHitTesting(false)
        }
        .task {
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { pulse = true }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeIn(duration: 0.25)) { flash = 1 }
            try? await Task.sleep(for: .seconds(0.3))
            revealed = true
            Sound.shared.play(.evolve)
            Haptic.success()
            withAnimation(.easeOut(duration: 1.2)) { flash = 0 }
        }
    }
}
