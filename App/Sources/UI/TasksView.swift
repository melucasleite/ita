import GameCore
import SwiftUI

struct TasksView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var managing = false
    @State private var reacting: TaskItem?
    @State private var awarding: TaskItem?
    @State private var photographing: TaskItem?
    @State private var viewing: TaskItem?
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if model.isKeeper, !model.surpriseActs.isEmpty {
                        SectionTitle("Surprises from \(model.partnerName)")
                        ForEach(model.surpriseActs) { row($0) }
                    }

                    SectionTitle("Today")
                    if model.todaysChores.isEmpty {
                        emptyToday
                    } else {
                        ForEach(model.todaysChores) { row($0) }
                    }

                    if !model.specialTasks.isEmpty {
                        SectionTitle("Special tasks")
                        ForEach(model.specialTasks) { row($0) }
                    }
                    if !model.togetherQuests.isEmpty {
                        SectionTitle("Time together")
                        ForEach(model.togetherQuests) { row($0) }
                    }
                    if !model.isKeeper, !model.surpriseActs.isEmpty {
                        SectionTitle("Your surprises")
                        ForEach(model.surpriseActs) { row($0) }
                    }
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle(model.isKeeper ? "Chores" : "To-do")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.isKeeper {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Routine") { managing = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            adding = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .accessibilityLabel("Add")
                    }
                }
            }
            .refreshable { await model.refresh() }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.pixel(16, bold: true))
                        .pixelPanel(fill: Color(hex: 0xFFE1E8), padding: 10)
                        .fixedSize()
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: toast)
            .sheet(isPresented: $adding) { TaskEditor() }
            .sheet(isPresented: $managing) { RoutineView() }
            .sheet(item: $reacting) { ReactSheet(task: $0) }
            .sheet(item: $awarding) { AwardSheet(task: $0) }
            .sheet(item: $viewing) { PhotoSheet(task: $0) }
            .fullScreenCover(item: $photographing) { task in
                ImagePicker { image in
                    Task {
                        if await model.attachPhoto(image, to: task) {
                            Haptic.success()
                            show("Photo added")
                        }
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    private var emptyToday: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isKeeper {
                Text(model.chores.isEmpty ? "No chores yet" : "Nothing scheduled today")
                    .font(.pixel(18, bold: true))
                Text("Add your own with +, or start with a handful of everyday ones.")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
                if model.chores.isEmpty {
                    Button("Add starter chores") { Task { await model.addStarterChores() } }
                        .buttonStyle(PixelButtonStyle())
                }
            } else {
                Text("Nothing to do today").font(.pixel(18, bold: true))
                Text("\(model.partnerName.capitalized) hasn't set any chores for today. Enjoy it.")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
            }
        }
        .pixelPanel()
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if toast == message { toast = nil }
        }
    }

    // MARK: - Row

    private func row(_ task: TaskItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: task.category.symbol)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(task.isDone ? Palette.inkSoft : task.category.color, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2))

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.pixel(17, bold: true))
                    .strikethrough(task.isDone && task.kind != .surprise, color: Palette.inkSoft)
                Text(subtitle(task)).font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                if let note = task.note, !note.isEmpty {
                    Label(note, systemImage: "text.bubble.fill")
                        .font(.pixel(14)).foregroundStyle(Palette.heart)
                }
            }
            Spacer(minLength: 4)
            action(task)
        }
        .pixelPanel(fill: task.status == .touchUp ? Color(hex: 0xFFF0C9) : Palette.panel, padding: 10)
        .contextMenu {
            if model.isKeeper, !task.rewarded, task.kind != .chore {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    Task { await model.delete(task) }
                }
            }
        }
    }

    private func subtitle(_ task: TaskItem) -> String {
        let hearts = task.kind == .surprise && !task.rewarded ? "waiting for hearts" : "\(task.points + task.bonusPoints) ♥\u{FE0E}"
        if task.status == .touchUp { return "\(hearts) · needs a little touch-up" }
        if task.isDone, let done = task.completedAt {
            return "\(hearts) · done \(done.formatted(date: .omitted, time: .shortened))"
        }
        if task.kind == .together {
            let mine = task.confirmed(by: model.role)
            let theirs = task.confirmed(by: model.isKeeper ? .caretaker : .keeper)
            if mine { return "\(hearts) · waiting for \(model.partnerName)" }
            if theirs { return "\(hearts) · \(model.partnerName) says you did it" }
        }
        let due =
            task.dueDay == model.today
            ? "by \(task.dueAt.formatted(date: .omitted, time: .shortened))"
            : "by \(task.dueAt.formatted(.dateTime.weekday().month().day()))"
        return "\(hearts) · \(due)"
    }

    @ViewBuilder
    private func action(_ task: TaskItem) -> some View {
        switch (task.kind, model.isKeeper) {
        case (.together, _) where !task.isDone && !task.confirmed(by: model.role):
            Button("We did it") {
                Task {
                    if await model.confirmTogether(task) {
                        Haptic.success()
                        Sound.shared.play(.heart)
                        show("Lovely. Ita approves.")
                    }
                }
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.heart, compact: true))
            .accessibilityLabel("We did it: \(task.title)")

        case (.chore, false), (.special, false):
            if task.isDone {
                HStack(spacing: 10) {
                    Button {
                        if task.photoPath == nil { photographing = task } else { viewing = task }
                    } label: {
                        Image(systemName: task.photoPath == nil ? "camera" : "photo.fill")
                            .font(.title3)
                            .foregroundStyle(Palette.inkSoft)
                    }
                    .accessibilityLabel(task.photoPath == nil ? "Add a photo of \(task.title)" : "See the photo of \(task.title)")
                    Image(systemName: task.hearted ? "heart.fill" : "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(task.hearted ? Palette.heart : Palette.leaf)
                }
            } else {
                Button("Done") {
                    Task {
                        if await model.complete(task) {
                            Haptic.success()
                            Sound.shared.play(.done)
                            show(task.rewarded ? "All touched up!" : "+\(task.points) ♥\u{FE0E}  Ita is happy!")
                        }
                    }
                }
                .buttonStyle(PixelButtonStyle(compact: true))
                .accessibilityLabel("Mark done: \(task.title)")
            }

        case (.chore, true), (.special, true):
            if task.isDone {
                HStack(spacing: 10) {
                    if task.photoPath != nil {
                        Image(systemName: "photo.fill").foregroundStyle(Palette.inkSoft)
                            .accessibilityLabel("Has a photo")
                    }
                    Button {
                        reacting = task
                    } label: {
                        Image(systemName: task.hearted ? "heart.fill" : "heart")
                            .font(.title2)
                            .foregroundStyle(Palette.heart)
                    }
                    .accessibilityLabel("React to \(task.title)")
                }
            } else {
                Image(systemName: "hourglass").foregroundStyle(Palette.inkSoft)
            }

        case (.surprise, true) where !task.rewarded:
            Button("Award") { awarding = task }
                .buttonStyle(PixelButtonStyle(fill: Palette.heart, compact: true))
                .accessibilityLabel("Award hearts for \(task.title)")

        default:
            Image(systemName: task.isDone && (task.kind != .surprise || task.rewarded) ? "checkmark.circle.fill" : "hourglass")
                .font(.title2)
                .foregroundStyle(task.isDone ? Palette.leaf : Palette.inkSoft)
        }
    }
}

/// A task's proof photo, loaded through a short-lived signed link.
struct ProofPhoto: View {
    @Environment(AppModel.self) private var model
    let task: TaskItem
    @State private var url: URL?

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Text("Loading photo…").font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                .frame(maxWidth: .infinity, minHeight: 80)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3))
        .task { url = await model.photoURL(for: task) }
        .accessibilityLabel("Photo of \(task.title)")
    }
}

struct PhotoSheet: View {
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(task.title).font(.pixel(22, bold: true))
            ProofPhoto(task: task)
            Spacer(minLength: 0)
        }
        .padding(20)
        .farmPage()
        .presentationDetents([.medium, .large])
    }
}

/// The camera where there is one, otherwise the photo library.
struct ImagePicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ImagePicker
        init(_ parent: ImagePicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { parent.onPick(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// The keeper's optional reactions to a finished task.
struct ReactSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var note = ""
    @State private var bonus = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(task.title).font(.pixel(22, bold: true))
            if task.photoPath != nil { ProofPhoto(task: task).frame(maxHeight: 220) }
            PixelField(title: "Add a note (optional)", text: $note)

            if !task.hearted {
                Stepper(value: $bonus, in: 1...50) {
                    Text("Bonus: \(bonus) ♥\u{FE0E}").font(.pixel(17, bold: true))
                }
                Button {
                    send("heart")
                } label: {
                    Label("Send a heart", systemImage: "heart.fill")
                }
                .buttonStyle(PixelButtonStyle(fill: Palette.heart))
            }
            Button {
                send("note")
            } label: {
                Label("Just the note", systemImage: "text.bubble.fill")
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.wood))
            .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)

            Button {
                send("touch_up")
            } label: {
                Label("Needs a little touch-up", systemImage: "paintbrush.fill")
            }
            .buttonStyle(PixelButtonStyle(fill: Palette.inkSoft))
            Text("A touch-up reopens the task. It never takes hearts away.")
                .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
            Spacer()
        }
        .padding(20)
        .farmPage()
        .presentationDetents([.medium, .large])
    }

    private func send(_ reaction: String) {
        Task {
            if await model.react(to: task, reaction, note: note, bonus: bonus) {
                Haptic.success()
                dismiss()
            }
        }
    }
}

struct AwardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var points = 15
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(model.partnerName.capitalized) did something nice").font(.pixel(20, bold: true))
            Text("\u{201C}\(task.title)\u{201D}").font(.pixel(18))
            Stepper(value: $points, in: 1...100, step: 5) {
                Text("Worth \(points) ♥\u{FE0E}").font(.pixel(17, bold: true))
            }
            PixelField(title: "Say thanks (optional)", text: $note)
            Button("Award hearts") {
                Task {
                    if await model.awardSurprise(task, points: points, note: note) {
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

/// Adds a routine chore, a special task or a time-together quest; also edits a chore.
struct TaskEditor: View {
    enum Kind: String, CaseIterable, Identifiable {
        case routine = "Routine", special = "Special", together = "Together"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var editing: Chore?

    @State private var kind: Kind = .routine
    @State private var title = ""
    @State private var category: NeedKind = .cozy
    @State private var points = 10
    @State private var recurrence: Recurrence = .daily
    @State private var weekdays: Set<Int> = []
    @State private var date = Date.now
    @State private var time = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: .now)!

    private var valid: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            && (kind != .routine || recurrence != .weekly || !weekdays.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if editing == nil {
                        Picker("", selection: $kind) {
                            ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(blurb).font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                    }

                    PixelField(title: placeholder, text: $title)

                    if kind != .together {
                        SectionTitle("Fills")
                        CategoryPicker(selection: $category)
                    }

                    Stepper(value: $points, in: 5...(kind == .routine ? 100 : 300), step: 5) {
                        Text("Worth \(points) ♥\u{FE0E}").font(.pixel(17, bold: true))
                    }
                    .pixelPanel(padding: 10)

                    if kind == .routine {
                        SectionTitle("How often")
                        Picker("", selection: $recurrence) {
                            ForEach(Recurrence.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if recurrence == .weekly { weekdayPicker }
                    }

                    VStack(spacing: 8) {
                        if kind != .routine || recurrence == .once {
                            DatePicker("Day", selection: $date, in: Date.now..., displayedComponents: .date)
                        }
                        DatePicker("Due by", selection: $time, displayedComponents: .hourAndMinute)
                    }
                    .font(.pixel(17))
                    .pixelPanel(padding: 10)
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle(editing == nil ? "New" : "Edit chore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!valid)
                }
            }
            .onAppear(perform: load)
        }
    }

    private var blurb: String {
        switch kind {
        case .routine: "Shows up on the to-do list on the days you choose."
        case .special: "A one-off with bonus hearts. Special tasks are what make Ita evolve."
        case .together: "Quality time. It only counts once you have both tapped \u{201C}We did it\u{201D}."
        }
    }

    private var placeholder: String {
        switch kind {
        case .routine: "Do the dishes"
        case .special: "Fix the squeaky door"
        case .together: "Evening walk, phones away"
        }
    }

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { day in
                let on = weekdays.contains(day)
                Button {
                    if on { weekdays.remove(day) } else { weekdays.insert(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[day])
                        .font(.pixel(16, bold: true))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(on ? .white : Palette.ink)
                        .background(on ? Palette.leaf : Palette.panel, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func load() {
        guard let editing else { return }
        kind = .routine
        title = editing.title
        category = editing.category
        points = editing.points
        recurrence = editing.recurrence
        weekdays = Set(editing.weekdays)
        if let day = editing.dueDate.flatMap(Day.date) { date = max(day, .now) }
        let parts = editing.dueTime.split(separator: ":").compactMap { Int($0) }
        if parts.count >= 2,
            let parsed = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now)
        {
            time = parsed
        }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let dueTime = String(format: "%02d:%02d", clock.hour ?? 21, clock.minute ?? 0)
        let due =
            Calendar.current.date(
                bySettingHour: clock.hour ?? 21, minute: clock.minute ?? 0, second: 0, of: date) ?? date

        Task {
            let saved: Bool
            switch kind {
            case .routine:
                let dueDate = recurrence == .once ? Day.string(date) : nil
                let days = recurrence == .weekly ? weekdays.sorted() : []
                if var chore = editing {
                    chore.title = name
                    chore.category = category
                    chore.points = points
                    chore.recurrence = recurrence
                    chore.weekdays = days
                    chore.dueDate = dueDate
                    chore.dueTime = dueTime
                    saved = await model.update(chore)
                } else if let household = model.household {
                    saved = await model.addChore(
                        NewChore(
                            householdId: household.id, title: name, category: category, points: points,
                            recurrence: recurrence, weekdays: days, dueDate: dueDate, dueTime: dueTime))
                } else {
                    saved = false
                }
            case .special:
                saved = await model.addTask(kind: .special, title: name, category: category, points: points, due: due)
            case .together:
                saved = await model.addTask(kind: .together, title: name, category: .together, points: points, due: due)
            }
            if saved { dismiss() }
        }
    }
}

/// The keeper's list of recurring chores.
struct RoutineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Chore?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if model.chores.isEmpty {
                        Text("No routine chores yet. Add one from the + button.")
                            .foregroundStyle(Palette.inkSoft)
                            .pixelPanel()
                    }
                    ForEach(model.chores) { chore in
                        HStack(spacing: 12) {
                            Image(systemName: chore.category.symbol)
                                .foregroundStyle(chore.category.color)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chore.title).font(.pixel(17, bold: true))
                                Text("\(chore.points) ♥\u{FE0E} · \(chore.schedule)\(chore.active ? "" : " · paused")")
                                    .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                            }
                            Spacer()
                            Menu {
                                Button("Edit", systemImage: "pencil") { editing = chore }
                                Button(chore.active ? "Pause" : "Resume", systemImage: chore.active ? "pause" : "play") {
                                    var changed = chore
                                    changed.active.toggle()
                                    Task { await model.update(changed) }
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    Task { await model.delete(chore) }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title3)
                            }
                            .accessibilityLabel("Options for \(chore.title)")
                        }
                        .pixelPanel(fill: chore.active ? Palette.panel : Palette.empty, padding: 10)
                    }
                }
                .padding(16)
                .readableColumn()
            }
            .farmPage()
            .navigationTitle("Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editing) { TaskEditor(editing: $0) }
        }
    }
}
