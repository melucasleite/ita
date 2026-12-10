import GameCore
import SwiftUI

struct TasksView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var managing = false
    @State private var editing: Chore?
    @State private var editingTask: TaskItem?
    @State private var reacting: TaskItem?
    @State private var awarding: TaskItem?
    @State private var photographing: TaskItem?
    @State private var viewing: TaskItem?
    @State private var undoing: TaskItem?
    @State private var toast: Toast?

    /// The little message at the bottom. After a "Done" tap it carries an Undo button.
    private struct Toast: Equatable {
        var message: String
        var undo: TaskItem?
    }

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
                        ForEach(model.todaysChoresByCategory, id: \.category) { group in
                            CategoryHeader(category: group.category, detail: progress(group.tasks))
                            ForEach(group.tasks) { row($0) }
                        }
                    }

                    if !model.specialTasks.isEmpty {
                        SectionTitle("Special tasks")
                        ForEach(model.specialTasks) { row($0) }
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
            .refreshable { await model.refresh() }
            .overlay(alignment: .bottom) {
                if let toast {
                    HStack(spacing: 12) {
                        Text(toast.message).font(.pixel(16, bold: true))
                        if let task = toast.undo {
                            Button("Undo") { undo(task) }
                                .buttonStyle(PixelButtonStyle(fill: Palette.wood, compact: true))
                                .accessibilityLabel("Undo: \(task.title)")
                        }
                    }
                    .pixelPanel(fill: Color(hex: 0xFFE1E8), padding: 10)
                    .fixedSize()
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: toast)
            .sheet(isPresented: $adding) { TaskEditor() }
            .sheet(isPresented: $managing) { RoutineView() }
            .sheet(item: $editing) { TaskEditor(editing: $0) }
            .sheet(item: $editingTask) { TaskEditor(editingTask: $0) }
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
                Text("No chores are set for today. Enjoy it, or add one with +.")
                    .font(.pixel(15)).foregroundStyle(Palette.inkSoft)
            }
        }
        .pixelPanel()
    }

    /// How far along a group is, for the right of its heading.
    private func progress(_ tasks: [TaskItem]) -> String {
        let done = tasks.filter(\.isDone).count
        return done == tasks.count ? "all done" : "\(done) of \(tasks.count) done"
    }

    /// Shows a message for a moment. With `undo`, it stays a little longer and offers to take the tap back.
    private func show(_ message: String, undo task: TaskItem? = nil) {
        let shown = Toast(message: message, undo: task)
        toast = shown
        Task {
            try? await Task.sleep(for: .seconds(task == nil ? 2.5 : 6))
            if toast == shown { toast = nil }
        }
    }

    private func undo(_ task: TaskItem) {
        toast = nil
        Task {
            if await model.undo(task) {
                Haptic.tap()
                show("Undone. It's back on the list.")
            }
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
            // A chore on the list is one day of a routine chore; these change the routine itself.
            if let chore = model.chore(behind: task) {
                Button("Edit chore", systemImage: "pencil") { editing = chore }
                Button("Remove chore", systemImage: "trash", role: .destructive) {
                    Task { await model.delete(chore) }
                }
            }
            if model.canEdit(task) {
                Button("Edit task", systemImage: "pencil") { editingTask = task }
            }
            if model.isKeeper, !task.rewarded, task.kind != .chore {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    Task { await model.delete(task) }
                }
            }
            if model.canUndo(task) {
                Button("Undo", systemImage: "arrow.uturn.backward") { undoing = task }
            }
        }
    }

    private func subtitle(_ task: TaskItem) -> String {
        let hearts = task.kind == .surprise && !task.rewarded ? "waiting for hearts" : "\(task.points + task.bonusPoints) ♥\u{FE0E}"
        if task.status == .touchUp { return "\(hearts) · needs a little touch-up" }
        if task.isDone, let done = task.completedAt {
            return "\(hearts) · done \(done.formatted(date: .omitted, time: .shortened))"
        }
        let due =
            task.dueDay == model.today
            ? "by \(task.dueAt.formatted(date: .omitted, time: .shortened))"
            : "by \(task.dueAt.formatted(.dateTime.weekday().month().day()))"
        return "\(hearts) · \(due)"
    }

    /// The caretaker's tick on a finished task. For anything finished today,
    /// tapping it offers to take it back, in case "Done" was a slip.
    @ViewBuilder
    private func doneMark(_ task: TaskItem) -> some View {
        let mark = Image(systemName: task.hearted ? "heart.fill" : "checkmark.circle.fill")
            .font(.title2)
            .foregroundStyle(task.hearted ? Palette.heart : Palette.leaf)
        if model.canUndo(task) {
            Button {
                Haptic.tap()
                undoing = task
            } label: {
                mark.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Finished: \(task.title)")
            .accessibilityHint("Offers to undo it")
            // Asked from the tick itself, so the question points at the task it is about.
            .confirmationDialog(
                "Undo \u{201C}\(task.title)\u{201D}?",
                isPresented: Binding(
                    get: { undoing?.id == task.id },
                    set: { if !$0, undoing?.id == task.id { undoing = nil } }),
                titleVisibility: .visible
            ) {
                Button("Undo it", role: .destructive) { undo(task) }
                Button("Keep it done", role: .cancel) {}
            } message: {
                Text("It goes back on your list, and what it earned goes back too.")
            }
        } else {
            mark.accessibilityLabel("Finished: \(task.title)")
        }
    }

    @ViewBuilder
    private func action(_ task: TaskItem) -> some View {
        switch (task.kind, model.isKeeper) {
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
                    doneMark(task)
                }
            } else {
                Button("Done") {
                    Task {
                        if await model.complete(task) {
                            Haptic.success()
                            Sound.shared.play(.done)
                            // The task as it is now, so the toast can offer to take the tap back.
                            let finished = model.tasks.first { $0.id == task.id }
                            show(
                                task.rewarded ? "All touched up!" : "+\(task.points) ♥\u{FE0E}  Ita is happy!",
                                undo: finished.flatMap { model.canUndo($0) ? $0 : nil })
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

/// The heading over one need's chores in a grouped list: its icon and name, and a count on the right.
struct CategoryHeader: View {
    var category: NeedKind
    var detail: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: category.symbol)
                .font(.footnote)
                .foregroundStyle(category.color)
                .accessibilityHidden(true)
            Text(category.title).font(.pixel(17, bold: true))
            Spacer(minLength: 8)
            Text(detail).font(.pixel(14)).foregroundStyle(Palette.inkSoft)
        }
        .padding(.top, 6)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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

/// Adds a routine chore or a special task; also edits a chore, or a special task that is still open.
/// Either person can do all of it; the keeper is told what the caretaker adds or changes.
struct TaskEditor: View {
    enum Kind: String, CaseIterable, Identifiable {
        case routine = "Routine", special = "Special"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var editing: Chore?
    var editingTask: TaskItem?

    private var isEditing: Bool { editing != nil || editingTask != nil }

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
                    if !isEditing {
                        Picker("", selection: $kind) {
                            ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(blurb).font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                    } else if !model.isKeeper {
                        Text("\(model.partnerName.capitalized) is told what you change, and has the last word on the hearts.")
                            .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                    }

                    PixelField(title: placeholder, text: $title)

                    SectionTitle("Fills")
                    CategoryPicker(selection: $category)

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
            .navigationTitle(editing != nil ? "Edit chore" : editingTask != nil ? "Edit special task" : "New")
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
        case .routine:
            model.isKeeper
                ? "Shows up on the to-do list on the days you choose."
                : "Goes on your to-do list on the days you choose. \(model.partnerName.capitalized) can change it, and what it is worth."
        case .special:
            model.isKeeper
                ? "A one-off with bonus hearts. Special tasks are what make Ita evolve."
                : "A one-off with bonus hearts. Special tasks are what make Ita evolve. \(model.partnerName.capitalized) is told, and can change it and what it is worth."
        }
    }

    private var placeholder: String {
        switch kind {
        case .routine: "Do the dishes"
        case .special: "Fix the squeaky door"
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
        if let task = editingTask {
            kind = .special
            title = task.title
            category = task.category
            points = task.points
            // An overdue task keeps its time of day and moves to today, the earliest day the picker offers.
            date = max(task.dueAt, .now)
            time = task.dueAt
        }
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
                if let task = editingTask {
                    saved = await model.update(task, title: name, category: category, points: points, due: due)
                } else {
                    saved = await model.addSpecialTask(title: name, category: category, points: points, due: due)
                }
            }
            if saved { dismiss() }
        }
    }
}

/// The list of recurring chores. Either person can edit, pause or remove one,
/// and hold and drag one to move it within its need; today's to-do list follows
/// that order. The keeper is told about what the caretaker changes.
struct RoutineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Chore?

    var body: some View {
        NavigationStack {
            List {
                if model.chores.isEmpty {
                    Text("No routine chores yet. Add one from the + button.")
                        .foregroundStyle(Palette.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pixelPanel()
                        .routineRow()
                } else if model.chores.count > 1 {
                    Text("Hold a chore and drag it to change the order. The to-do list follows it.")
                        .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                        .routineRow()
                }
                ForEach(model.choresByCategory, id: \.category) { group in
                    CategoryHeader(
                        category: group.category,
                        detail: group.chores.count == 1 ? "1 chore" : "\(group.chores.count) chores")
                        .routineRow()
                    ForEach(group.chores) { row($0).routineRow() }
                        .onMove { source, destination in
                            Haptic.tap()
                            Task { await model.moveChores(in: group.category, from: source, to: destination) }
                        }
                }
                if !model.isKeeper, !model.chores.isEmpty {
                    Text("\(model.partnerName.capitalized) is told when you change or remove one.")
                        .font(.pixel(13)).foregroundStyle(Palette.inkSoft)
                        .routineRow()
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .readableColumn()
            .farmPage()
            .navigationTitle("Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editing) { TaskEditor(editing: $0) }
        }
    }

    private func row(_ chore: Chore) -> some View {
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

extension View {
    /// A row of the Routine list that looks like the rest of the farm: no list chrome.
    fileprivate func routineRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }
}
