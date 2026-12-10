import PencilKit
import SwiftUI

/// The rewards gallery. Hearts only count up; every 1,000 of them and every
/// evolution unlocks a reward. The keeper decides what each one is (a photo, a
/// doodle or a special message) and gives it whenever she likes.
struct RewardsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Gift?
    @State private var viewing: Gift?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    progress

                    if !model.unlockedGifts.isEmpty {
                        SectionTitle(model.isKeeper ? "Unlocked: pick what they are" : "Unlocked")
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(model.unlockedGifts) { tile($0) }
                        }
                    }

                    if !model.pendingGifts.isEmpty {
                        SectionTitle(model.isKeeper ? "Pending: give them when you like" : "On the way")
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(model.pendingGifts) { tile($0) }
                        }
                    }

                    if !model.completedGifts.isEmpty {
                        SectionTitle("Completed")
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(model.completedGifts) { tile($0) }
                        }
                    }

                    SectionTitle("Coming up")
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(model.upcomingGifts) { upcoming($0) }
                    }
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle("Rewards")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.refresh() }
            .sheet(item: $editing) { GiftEditor(gift: $0) }
            .sheet(item: $viewing) {
                GiftViewer(gift: $0) { gift in
                    viewing = nil
                    // Let the viewer slide away before the editor comes up.
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        editing = gift
                    }
                }
            }
        }
    }

    private var progress: some View {
        let per = AppModel.heartsPerReward
        let into = model.hearts % per
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Chip(symbol: "heart.fill", text: model.hearts.formatted(), color: Palette.heart)
                    .explained(.hearts(model.hearts, role: model.role, partner: model.partnerName))
                Text("hearts earned").font(.pixel(15)).foregroundStyle(Palette.inkSoft)
                Spacer()
            }
            BlockBar(value: Double(into) / Double(per), color: Palette.heart)
            Text("\((per - into).formatted()) to the next reward. Each evolution unlocks one too.")
                .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
        }
        .pixelPanel()
    }

    private func tile(_ gift: Gift) -> some View {
        Button {
            Haptic.tap()
            if gift.status == .completed || !model.isKeeper {
                viewing = gift
            } else {
                editing = gift
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                GiftThumbnail(gift: gift)
                    .frame(height: 110)
                    .frame(maxWidth: .infinity)
                Text(gift.title ?? gift.kind?.title ?? "A reward").font(.pixel(15, bold: true))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(caption(gift)).font(.pixel(12)).foregroundStyle(Palette.inkSoft)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Palette.ink)
            .pixelPanel(fill: gift.status == .completed ? Palette.panel : Color(hex: 0xFFE1E8), padding: 10)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if model.isKeeper {
                Button(gift.status == .unlocked ? "Pick" : "Edit", systemImage: "pencil") { editing = gift }
            }
        }
        .accessibilityLabel("\(gift.title ?? gift.kind?.title ?? "Reward") for \(gift.milestone)")
    }

    private func caption(_ gift: Gift) -> String {
        switch gift.status {
        case .unlocked:
            return model.isKeeper
                ? "\(gift.milestone). Tap to pick."
                : "\(gift.milestone). \(model.partnerName.capitalized) is picking."
        case .pending:
            return model.isKeeper
                ? "\(gift.milestone). Tap to give it."
                : "\(gift.milestone). Coming whenever she likes."
        case .completed:
            return "\(gift.milestone) · \(gift.completedAt?.formatted(.dateTime.month().day()) ?? "")"
        }
    }

    private func upcoming(_ next: AppModel.UpcomingGift) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Palette.empty)
                Image(systemName: next.source == .stage ? "sparkles" : "lock.fill")
                    .font(.system(size: 34)).foregroundStyle(Palette.inkSoft)
            }
            .frame(height: 70)
            Text(next.milestone).font(.pixel(15, bold: true))
            Text(next.detail).font(.pixel(12)).foregroundStyle(Palette.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pixelPanel(fill: Palette.panel.opacity(0.6), padding: 10)
    }
}

/// The picture, or the envelope, or a wrapped present while it is still a surprise.
struct GiftThumbnail: View {
    @Environment(AppModel.self) private var model
    let gift: Gift
    @State private var url: URL?

    var body: some View {
        // The white card sets the size; whatever goes on it is laid over it and
        // cut to it, so a tall or wide picture can never push the card out.
        RoundedRectangle(cornerRadius: 6).fill(.white)
            .overlay { content }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .task(id: gift.imagePath) { url = await model.imageURL(for: gift) }
    }

    @ViewBuilder
    private var content: some View {
        if gift.status == .completed, gift.imagePath != nil {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ProgressView()
            }
        } else if gift.status == .completed, let message = gift.message {
            Text(message).font(.pixel(13)).foregroundStyle(Palette.ink)
                .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Image(systemName: gift.kind?.symbol ?? "gift.fill")
                .font(.system(size: 40))
                .foregroundStyle(Palette.heart)
        }
    }
}

/// A completed reward, full size.
struct GiftViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let gift: Gift
    var onEdit: (Gift) -> Void
    @State private var url: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(gift.title ?? gift.kind?.title ?? "A reward").font(.pixel(22, bold: true))
                    Spacer()
                    if model.isKeeper {
                        Button("Edit") { onEdit(gift) }
                            .buttonStyle(PixelButtonStyle(fill: Palette.sun, compact: true))
                    }
                }
                Text("Unlocked at \(gift.milestone)").font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                if gift.status != .completed {
                    Text(
                        gift.kind == nil
                            ? "\(model.partnerName.capitalized) hasn't picked this one yet."
                            : "\(model.partnerName.capitalized) picked \(gift.kind!.title.lowercased()). It comes whenever she likes."
                    )
                    .font(.pixel(16)).pixelPanel()
                } else if gift.imagePath != nil {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3))
                }
                if gift.status == .completed, let message = gift.message {
                    Text(message).font(.pixel(18)).frame(maxWidth: .infinity, alignment: .leading)
                        .pixelPanel(fill: Color(hex: 0xFFE1E8))
                }
            }
            .padding(20)
        }
        .farmPage()
        .presentationDetents([.medium, .large])
        .task { url = await model.imageURL(for: gift) }
    }
}

/// The keeper picks what a reward is, fills it in, and gives it now or later.
/// A reward already given can be edited.
struct GiftEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let gift: Gift

    @State private var kind: Gift.Kind?
    @State private var title = ""
    @State private var message = ""
    @State private var image: UIImage?
    @State private var existingURL: URL?
    @State private var photographing = false
    @State private var doodling = false
    @State private var saving = false

    init(gift: Gift) {
        self.gift = gift
        _kind = State(initialValue: gift.kind)
        _title = State(initialValue: gift.title ?? "")
        _message = State(initialValue: gift.message ?? "")
    }

    private var keepsExistingImage: Bool { image == nil && kind == gift.kind && gift.imagePath != nil }
    private var hasContent: Bool {
        switch kind {
        case .message: !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .photo, .doodle: image != nil || keepsExistingImage
        case nil: false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Unlocked at \(gift.milestone)").font(.pixel(15)).foregroundStyle(Palette.inkSoft)

                    Text("What will it be?").font(.pixel(18, bold: true))
                    HStack(spacing: 8) {
                        ForEach(Gift.Kind.allCases) { option in
                            Button {
                                Haptic.tap()
                                kind = option
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: option.symbol).font(.title2)
                                    Text(option.title).font(.pixel(14, bold: true))
                                }
                                .frame(maxWidth: .infinity)
                                .foregroundStyle(kind == option ? .white : Palette.ink)
                                .pixelPanel(fill: kind == option ? Palette.heart : Palette.panel, padding: 10)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(kind == option ? .isSelected : [])
                        }
                    }

                    if let kind {
                        PixelField(title: "Call it something (optional)", text: $title)
                        content(for: kind)
                    }

                    if gift.status == .completed {
                        Button(saving ? "Saving…" : "Save changes") { save(complete: true) }
                            .buttonStyle(PixelButtonStyle(fill: Palette.heart))
                            .disabled(!hasContent || saving)
                    } else {
                        Button(saving ? "Giving…" : "Give it now") { save(complete: true) }
                            .buttonStyle(PixelButtonStyle(fill: Palette.heart))
                            .disabled(!hasContent || saving)
                        Button("Save for later") { save(complete: false) }
                            .buttonStyle(PixelButtonStyle(fill: Palette.sun))
                            .disabled(kind == nil || saving)
                        Text("Saving for later tells \(model.partnerName) what's coming. Give it whenever you like.")
                            .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                    }
                }
                .padding(20)
            }
            .farmPage()
            .navigationTitle(gift.status == .unlocked ? "Pick a reward" : "Edit reward")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fullScreenCover(isPresented: $photographing) {
                ImagePicker { image = $0 }.ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $doodling) {
                DoodlePad { image = $0 }
            }
            .task { existingURL = await model.imageURL(for: gift) }
        }
    }

    @ViewBuilder
    private func content(for kind: Gift.Kind) -> some View {
        switch kind {
        case .message:
            TextEditor(text: $message)
                .font(.pixel(17))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                .padding(8)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(.white)
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2)
                    })
                .accessibilityLabel("Your message")
        case .photo, .doodle:
            preview
            Button(kind == .photo
                ? (image == nil && !keepsExistingImage ? "Take a photo" : "Retake the photo")
                : (image == nil && !keepsExistingImage ? "Draw a doodle" : "Draw it again")) {
                if kind == .photo { photographing = true } else { doodling = true }
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.sky))
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3))
        } else if keepsExistingImage {
            AsyncImage(url: existingURL) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                .frame(maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func save(complete: Bool) {
        guard let kind else { return }
        saving = true
        Task {
            let saved = await model.save(
                gift, kind: kind, title: title.trimmingCharacters(in: .whitespaces), message: message,
                image: image, keepImage: keepsExistingImage, complete: complete)
            saving = false
            if saved {
                if complete { Haptic.success() }
                dismiss()
            }
        }
    }
}

/// A blank page and Apple's pen tools, for drawing a doodle with a finger.
struct DoodlePad: View {
    var onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()

    var body: some View {
        NavigationStack {
            CanvasView(canvas: canvas)
                .background(.white)
                .navigationTitle("Doodle")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .principal) {
                        HStack {
                            Button { canvas.undoManager?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                                .accessibilityLabel("Undo")
                            Button { canvas.drawing = PKDrawing() } label: { Image(systemName: "trash") }
                                .accessibilityLabel("Clear")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            let bounds = canvas.bounds
                            // Render in light mode, so dark ink stays dark on the white page.
                            var ink = UIImage()
                            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                                ink = canvas.drawing.image(from: bounds, scale: UIScreen.main.scale)
                            }
                            let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
                                UIColor.white.setFill()
                                context.fill(bounds)
                                ink.draw(in: bounds)
                            }
                            if !canvas.drawing.strokes.isEmpty { onDone(image) }
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct CanvasView: UIViewRepresentable {
    let canvas: PKCanvasView

    final class Coordinator {
        let picker = PKToolPicker()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKCanvasView {
        let picker = context.coordinator.picker
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .white
        canvas.isOpaque = true
        canvas.overrideUserInterfaceStyle = .light
        canvas.tool = PKInkingTool(.pen, color: UIColor(Palette.ink), width: 6)
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {}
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
