import SwiftUI

struct RewardsView: View {
    @Environment(AppModel.self) private var model
    @State private var newTitle = ""
    @State private var newCost = 50
    @State private var redeeming: Reward?
    @State private var pricing: Reward?
    @State private var price = 50

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    HStack {
                        Chip(symbol: "heart.fill", text: "\(model.hearts)", color: Palette.heart)
                            .explained(.hearts(model.hearts, role: model.role, partner: model.partnerName))
                        Text(model.isKeeper ? "hearts \(model.partnerName) has saved" : "hearts to spend")
                            .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
                        Spacer()
                    }

                    if !model.pendingCoupons.isEmpty {
                        SectionTitle(model.isKeeper ? "Coupons to honor" : "Your coupons")
                        ForEach(model.pendingCoupons) { coupon($0) }
                    }

                    SectionTitle("Rewards")
                    if model.catalog.isEmpty {
                        emptyCatalog
                    }
                    ForEach(model.catalog) { reward($0) }

                    if model.isKeeper { addReward }

                    SectionTitle("Wishlist")
                    ForEach(model.wishlist) { wish($0) }
                    if !model.isKeeper { suggest }
                    if model.isKeeper, model.wishlist.isEmpty {
                        Text("\(model.partnerName.capitalized) can suggest rewards here for you to price.")
                            .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !model.honoredCoupons.isEmpty {
                        SectionTitle("Enjoyed")
                        ForEach(model.honoredCoupons.prefix(8)) { coupon($0) }
                    }
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle("Rewards")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.refresh() }
            .confirmationDialog(
                redeeming.map { "Redeem \u{201C}\($0.title)\u{201D} for \($0.cost ?? 0) hearts?" } ?? "",
                isPresented: Binding(get: { redeeming != nil }, set: { if !$0 { redeeming = nil } }),
                titleVisibility: .visible
            ) {
                Button("Redeem") {
                    guard let reward = redeeming else { return }
                    Task { if await model.redeem(reward) { Haptic.success() } }
                }
                Button("Not yet", role: .cancel) {}
            }
            .alert(
                "Price for \u{201C}\(pricing?.title ?? "")\u{201D}",
                isPresented: Binding(get: { pricing != nil }, set: { if !$0 { pricing = nil } })
            ) {
                TextField("Hearts", value: $price, format: .number).keyboardType(.numberPad)
                Button("Set price") {
                    guard let reward = pricing, price > 0 else { return }
                    Task { await model.price(reward, cost: price) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var emptyCatalog: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No rewards yet").font(.pixel(18, bold: true))
            if model.isKeeper {
                Text("Rewards are what \(model.partnerName) saves hearts for. You decide what's on offer and what it costs.")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
                Button("Add starter rewards") { Task { await model.addStarterRewards() } }
                    .buttonStyle(PixelButtonStyle())
            } else {
                Text("\(model.partnerName.capitalized) hasn't added any yet. Put an idea on the wishlist below.")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
            }
        }
        .pixelPanel()
    }

    private func reward(_ reward: Reward) -> some View {
        let cost = reward.cost ?? 0
        return HStack(spacing: 12) {
            Image(systemName: "gift.fill").foregroundStyle(Palette.heart).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(reward.title).font(.pixel(17, bold: true))
                Text(
                    model.isKeeper || model.hearts >= cost
                        ? "\(cost) ♥\u{FE0E}" : "\(cost) ♥\u{FE0E} · \(cost - model.hearts) to go"
                )
                .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
            }
            Spacer()
            if model.isKeeper {
                Menu {
                    Button("Change price", systemImage: "tag") {
                        price = cost
                        pricing = reward
                    }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        Task { await model.delete(reward) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel("Options for \(reward.title)")
            } else {
                Button("Redeem") { redeeming = reward }
                    .buttonStyle(PixelButtonStyle(fill: Palette.heart, compact: true))
                    .disabled(model.hearts < cost)
                // The keeper is told when he removes one, and can add it again.
                Menu {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        Task { await model.delete(reward) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel("Options for \(reward.title)")
            }
        }
        .pixelPanel(padding: 10)
    }

    private func wish(_ reward: Reward) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "star.bubble.fill").foregroundStyle(Palette.sun).frame(width: 26)
            Text(reward.title).font(.pixel(17, bold: true))
            Spacer()
            if model.isKeeper {
                Button("Price it") {
                    price = 100
                    pricing = reward
                }
                .buttonStyle(PixelButtonStyle(fill: Palette.sun, compact: true))
            } else {
                Button {
                    Task { await model.delete(reward) }
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .accessibilityLabel("Withdraw \(reward.title)")
            }
        }
        .pixelPanel(padding: 10)
    }

    private func coupon(_ coupon: Redemption) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "ticket.fill")
                .foregroundStyle(coupon.honoredAt == nil ? Palette.heart : Palette.inkSoft)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(coupon.title).font(.pixel(16, bold: true))
                Text(
                    coupon.honoredAt.map { "Enjoyed \($0.formatted(.dateTime.month().day()))" }
                        ?? "Redeemed \(coupon.redeemedAt.formatted(.dateTime.month().day()))"
                )
                .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
            }
            Spacer()
            if coupon.honoredAt == nil, model.isKeeper {
                Button("Honored") {
                    Task { if await model.honor(coupon) { Haptic.success() } }
                }
                .buttonStyle(PixelButtonStyle(compact: true))
            }
        }
        .pixelPanel(fill: coupon.honoredAt == nil ? Color(hex: 0xFFE1E8) : Palette.panel, padding: 10)
    }

    private var addReward: some View {
        VStack(alignment: .leading, spacing: 10) {
            PixelField(title: "New reward, e.g. Breakfast in bed", text: $newTitle)
            Stepper(value: $newCost, in: 10...5000, step: 10) {
                Text("Costs \(newCost) ♥\u{FE0E}").font(.pixel(17, bold: true))
            }
            Button("Add reward") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                Task { if await model.addReward(title: title, cost: newCost) { newTitle = "" } }
            }
            .buttonStyle(PixelButtonStyle())
            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .pixelPanel()
    }

    private var suggest: some View {
        VStack(alignment: .leading, spacing: 10) {
            PixelField(title: "Wish for something…", text: $newTitle)
            Button("Add to wishlist") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                Task { if await model.addReward(title: title, cost: nil) { newTitle = "" } }
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.sun))
            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .pixelPanel()
    }
}

/// The shared feed of what has happened on the farm, plus farm settings.
struct DiaryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let household = model.household, let profile = model.profile {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(household.name).font(.pixel(22, bold: true))
                            Text("\(profile.displayName) · \(profile.role.title)")
                            if let partner = model.partner {
                                Text("\(partner.displayName) · \(partner.role.title)")
                            } else {
                                Text("Invite code: \(household.inviteCode)")
                                    .font(.pixel(17, bold: true))
                                    .textSelection(.enabled)
                            }
                        }
                        .pixelPanel()
                    }

                    SectionTitle("Diary")
                    if model.events.isEmpty {
                        Text("Nothing has happened yet. It will.")
                            .foregroundStyle(Palette.inkSoft)
                            .pixelPanel()
                    }
                    ForEach(model.events) { event in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: event.symbol)
                                .foregroundStyle(Palette.heart)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title).font(.pixel(16, bold: true))
                                if let body = event.body, !body.isEmpty {
                                    Text(body).font(.pixel(14))
                                }
                                Text(event.createdAt.formatted(.relative(presentation: .named)))
                                    .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                            }
                            Spacer(minLength: 0)
                        }
                        .pixelPanel(padding: 10)
                    }

                    SectionTitle("Settings")
                    SettingsPanel()

                    Button("Sign out") { Task { await model.signOut() } }
                        .buttonStyle(PixelButtonStyle(fill: Palette.inkSoft))
                        .padding(.top, 10)
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle("Diary")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.refresh() }
        }
    }
}

/// Sound switches, plus which notifications arrive and when they stay quiet.
struct SettingsPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Sound.musicKey) private var musicOn = true
    @AppStorage(Sound.effectsKey) private var effectsOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Music", isOn: $musicOn)
            Toggle("Sound effects", isOn: $effectsOn)

            if let prefs = model.notificationPrefs {
                Divider().overlay(Palette.ink.opacity(0.3))
                Text("Notifications").font(.pixel(17, bold: true))
                ForEach(NotificationPrefs.groups(for: model.role)) { group in
                    Toggle(
                        group.title,
                        isOn: Binding(
                            get: { prefs.isOn(group) },
                            set: { on in
                                var changed = prefs
                                changed.set(group, on: on)
                                Task { await model.save(changed) }
                            }))
                }
                DatePicker(
                    "Quiet from", selection: time(\.quietStart, in: prefs), displayedComponents: .hourAndMinute)
                DatePicker(
                    "Quiet until", selection: time(\.quietEnd, in: prefs), displayedComponents: .hourAndMinute)
                Text("Nothing is delivered during quiet hours. It waits until they end.")
                    .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
            }
        }
        .font(.pixel(16))
        .tint(Palette.leaf)
        .pixelPanel()
    }

    /// Bridges a "HH:mm:ss" column to a time picker.
    private func time(_ keyPath: WritableKeyPath<NotificationPrefs, String>, in prefs: NotificationPrefs) -> Binding<Date> {
        Binding(
            get: {
                let parts = prefs[keyPath: keyPath].split(separator: ":").compactMap { Int($0) }
                return Calendar.current.date(
                    bySettingHour: parts.first ?? 22, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: .now) ?? .now
            },
            set: { date in
                let clock = Calendar.current.dateComponents([.hour, .minute], from: date)
                var changed = prefs
                changed[keyPath: keyPath] = String(format: "%02d:%02d:00", clock.hour ?? 0, clock.minute ?? 0)
                Task { await model.save(changed) }
            })
    }
}
