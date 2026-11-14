import GameCore
import SwiftUI

@main
struct MikaelagochiApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @AppStorage(Sound.musicKey) private var musicOn = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .tint(Palette.leafDark)
                .task { await model.start() }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    Sound.shared.updateMusic(active: phase == .active)
                    if phase == .active { Task { await model.refresh() } }
                }
                .onChange(of: musicOn) { Sound.shared.updateMusic(active: scenePhase == .active) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .loading:
                ZStack {
                    Palette.paper.ignoresSafeArea()
                    Text("Waking Ita up…").font(.pixel(20, bold: true)).foregroundStyle(Palette.ink)
                }
            case .signedOut:
                AuthView()
            case .needsHousehold:
                PairingView()
            case .ready:
                MainTabs()
            }
        }
        .alert(
            "Hmm", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @State private var tab = Int(ProcessInfo.processInfo.environment["MIKA_TAB"] ?? "") ?? 0

    var body: some View {
        TabView(selection: $tab) {
            FarmView()
                .tabItem { Label("Farm", systemImage: "house.fill") }
                .tag(0)
            TasksView()
                .tabItem { Label(model.isKeeper ? "Chores" : "To-do", systemImage: "checklist") }
                .badge(model.isKeeper ? 0 : model.openCount)
                .tag(1)
            RewardsView()
                .tabItem { Label("Rewards", systemImage: "gift.fill") }
                .badge(model.isKeeper ? model.pendingCoupons.count : 0)
                .tag(2)
            DiaryView()
                .tabItem { Label("Diary", systemImage: "book.fill") }
                .tag(3)
        }
        .fullScreenCover(
            item: Binding(get: { model.evolution }, set: { model.evolution = $0 })
        ) { _ in
            EvolutionCutscene(
                stage: model.farm?.stageValue ?? .bloom, name: model.farm?.name ?? "Ita",
                equipped: model.farm?.equipped ?? [:])
        }
    }
}
