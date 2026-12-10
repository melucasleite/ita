import Foundation
import GameCore
import Observation
import Supabase
import UIKit
import UserNotifications
import WidgetKit

/// Everything the app knows, and every action it can take.
/// Points, hearts and XP are only ever changed by database functions.
@MainActor
@Observable
final class AppModel {
    enum Phase { case loading, signedOut, needsHousehold, ready }

    var phase: Phase = .loading
    var profile: Profile?
    var partner: Profile?
    var household: Household?
    var farm: FarmState?
    var tasks: [TaskItem] = []
    var chores: [Chore] = []
    var gifts: [Gift] = []
    var events: [FeedEvent] = []
    var notificationPrefs: NotificationPrefs?

    var errorMessage: String?
    /// The newest thing worth a little fanfare (a heart, a level-up, an evolution…).
    var celebration: FeedEvent?
    /// Set when the caretaker finishes something, so Ita hops the next time the farm is on screen.
    var pendingCheer = false
    /// Set on both phones when Ita has just evolved; drives the cutscene.
    var evolution: FeedEvent?

    private let db = Backend.client
    private var channel: RealtimeChannelV2?
    private var realtimeTask: Task<Void, Never>?
    private var pendingRefresh: Task<Void, Never>?
    private var lastSeenEvent: Int?

    var role: Role { profile?.role ?? .caretaker }
    var isKeeper: Bool { role == .keeper }
    var partnerName: String { partner?.displayName ?? (isKeeper ? "your caretaker" : "your keeper") }

    // MARK: - Session

    func start() async {
        #if DEBUG
            // Lets screenshots and UI tests start signed in: MIKA_EMAIL / MIKA_PASSWORD.
            let environment = ProcessInfo.processInfo.environment
            if let email = environment["MIKA_EMAIL"], let password = environment["MIKA_PASSWORD"] {
                _ = try? await db.auth.signIn(email: email, password: password)
            }
        #endif
        for await (event, session) in db.auth.authStateChanges {
            switch event {
            case .initialSession, .signedIn:
                if session != nil { await loadProfile() } else { signedOut() }
            case .signedOut:
                signedOut()
            default:
                break
            }
        }
    }

    private func signedOut() {
        realtimeTask?.cancel()
        profile = nil
        partner = nil
        household = nil
        farm = nil
        tasks = []
        chores = []
        gifts = []
        events = []
        lastSeenEvent = nil
        notificationPrefs = nil
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
        phase = .signedOut
    }

    func signIn(email: String, password: String) async {
        await attempt(refresh: false) { try await self.db.auth.signIn(email: email, password: password) }
    }

    func signUp(email: String, password: String) async {
        await attempt(refresh: false) {
            let response = try await self.db.auth.signUp(email: email, password: password)
            if response.session == nil {
                self.errorMessage = "Check your email to confirm your account, then sign in."
            }
        }
    }

    func signOut() async {
        await attempt(refresh: false) { try await self.db.auth.signOut() }
    }

    private func loadProfile() async {
        do {
            let userID = try await db.auth.session.user.id
            let profiles: [Profile] = try await db.from("profiles").select().execute().value
            guard let mine = profiles.first(where: { $0.id == userID }) else {
                phase = .needsHousehold
                return
            }
            profile = mine
            partner = profiles.first { $0.id != userID }
            let households: [Household] = try await db.from("households").select().execute().value
            household = households.first
            await refresh()
            subscribe()
            phase = .ready
            await enablePush()
        } catch {
            errorMessage = Self.describe(error)
            if phase == .loading { phase = .signedOut }
        }
    }

    func createHousehold(name: String, displayName: String, role: Role) async {
        await attempt(refresh: false) {
            try await self.db.rpc(
                "create_household",
                params: [
                    "p_name": name, "p_display_name": displayName, "p_role": role.rawValue,
                    "p_timezone": TimeZone.current.identifier,
                ]
            ).execute()
            await self.loadProfile()
        }
    }

    func joinHousehold(code: String, displayName: String) async {
        await attempt(refresh: false) {
            try await self.db.rpc(
                "join_household", params: ["p_code": code, "p_display_name": displayName]
            ).execute()
            await self.loadProfile()
        }
    }

    // MARK: - Loading

    func refresh() async {
        guard profile != nil else { return }
        do {
            try await db.rpc("refresh_today").execute()
            let weekAgo = Day.string(Calendar.current.date(byAdding: .day, value: -7, to: .now)!)

            async let farmRows: [FarmState] = db.from("farm_state").select().execute().value
            async let taskRows: [TaskItem] = db.from("tasks").select()
                .gte("due_day", value: weekAgo).order("due_at").execute().value
            async let choreRows: [Chore] = db.from("chores").select().order("position").order("created_at").execute().value
            async let giftRows: [Gift] = db.from("gifts").select().order("unlocked_at").execute().value
            async let eventRows: [FeedEvent] = db.from("events").select()
                .order("id", ascending: false).limit(60).execute().value
            async let profileRows: [Profile] = db.from("profiles").select().execute().value
            async let prefRows: [NotificationPrefs] = db.from("notification_prefs").select().execute().value

            farm = try await farmRows.first
            tasks = try await taskRows
            chores = try await choreRows
            gifts = try await giftRows
            let newEvents = try await eventRows
            partner = try await profileRows.first { $0.id != profile?.id }
            notificationPrefs = try await prefRows.first
            noticeNewEvents(newEvents)
            events = newEvents
            saveWidgetSnapshot()
        } catch is CancellationError {
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    private static let festiveKinds: Set<String> = [
        "heart", "level_up", "evolution", "surprise_awarded", "honored", "love", "joined",
        "gift_unlocked", "gift_given",
    ]

    /// Worth a banner on the farm, but not a hop and a jingle: it may be bad news.
    static let quietKinds: Set<String> = ["happiness"]

    private func noticeNewEvents(_ newEvents: [FeedEvent]) {
        defer { lastSeenEvent = newEvents.first?.id ?? lastSeenEvent }
        guard let lastSeenEvent else { return }
        if let evolved = newEvents.first(where: { $0.id > lastSeenEvent && $0.kind == "evolution" }) {
            evolution = evolved
        }
        celebration =
            newEvents.first {
                $0.id > lastSeenEvent
                    && (Self.festiveKinds.contains($0.kind) || Self.quietKinds.contains($0.kind))
                    && ($0.recipient == nil || $0.recipient == role)
                    && $0.actorId != profile?.id
            } ?? celebration
    }

    private func subscribe() {
        realtimeTask?.cancel()
        let previous = channel
        let channel = db.channel("farm")
        let changes = channel.postgresChange(AnyAction.self, schema: "public")
        self.channel = channel
        realtimeTask = Task { [weak self] in
            await previous?.unsubscribe()
            try? await channel.subscribeWithError()
            for await _ in changes {
                self?.refreshSoon()
            }
        }
    }

    /// Several rows usually change at once; wait a beat and reload once.
    private func refreshSoon() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: - Tasks

    var today: String { Day.today }

    /// Today's chores in the Routine order, with finished ones sinking to the bottom.
    /// Missed chores from earlier days are deliberately left out: they cost a little
    /// health, but nobody gets nagged.
    var todaysChores: [TaskItem] {
        let order = Dictionary(uniqueKeysWithValues: chores.map { ($0.id, $0.position) })
        func rank(_ task: TaskItem) -> (Int, Int, Date) {
            (task.isDone ? 1 : 0, task.choreId.flatMap { order[$0] } ?? Int.max, task.dueAt)
        }
        return tasks.filter { $0.kind == .chore && $0.dueDay == today }
            .sorted { rank($0) < rank($1) }
    }

    /// Today's chores under the need each one fills, in the order the farm shows its needs.
    /// A need with nothing due today is left out.
    var todaysChoresByCategory: [(category: NeedKind, tasks: [TaskItem])] {
        let grouped = Dictionary(grouping: todaysChores, by: \.category)
        return NeedKind.allCases.compactMap { kind in grouped[kind].map { (kind, $0) } }
    }

    /// The routine, grouped the same way.
    var choresByCategory: [(category: NeedKind, chores: [Chore])] {
        let grouped = Dictionary(grouping: chores, by: \.category)
        return NeedKind.allCases.compactMap { kind in grouped[kind].map { (kind, $0) } }
    }

    var specialTasks: [TaskItem] {
        tasks.filter { $0.kind == .special && (!$0.isDone || $0.dueDay == today || isToday($0.completedAt)) }
    }

    var surpriseActs: [TaskItem] {
        tasks.filter { $0.kind == .surprise && (!$0.rewarded || isToday($0.completedAt)) }
    }

    var openCount: Int {
        (todaysChores + specialTasks).filter { !$0.isDone }.count
    }

    private func isToday(_ date: Date?) -> Bool {
        date.map(Calendar.current.isDateInToday) ?? false
    }

    @discardableResult
    func complete(_ task: TaskItem) async -> Bool {
        let done = await attempt {
            try await self.db.rpc("complete_task", params: ["p_task": task.id]).execute()
        }
        if done { pendingCheer = true }
        return done
    }

    /// A finished chore or special task can be taken back by the caretaker on the day it was done.
    func canUndo(_ task: TaskItem) -> Bool {
        !isKeeper && (task.kind == .chore || task.kind == .special) && task.isDone && isToday(task.completedAt)
    }

    /// Takes a completion back: its hearts and XP, and what it did for Ita and the streak.
    @discardableResult
    func undo(_ task: TaskItem) async -> Bool {
        let undone = await attempt {
            try await self.db.rpc("undo_task", params: ["p_task": task.id]).execute()
        }
        if undone { pendingCheer = false }
        return undone
    }

    @discardableResult
    func react(to task: TaskItem, _ reaction: String, note: String? = nil, bonus: Int = 5) async -> Bool {
        await attempt {
            try await self.db.rpc(
                "react_to_task",
                params: [
                    "p_task": AnyJSON.string(task.id.uuidString),
                    "p_reaction": .string(reaction),
                    "p_note": note.flatMap { $0.isEmpty ? nil : AnyJSON.string($0) } ?? .null,
                    "p_bonus": .integer(bonus),
                ]
            ).execute()
        }
    }

    @discardableResult
    func logSurprise(title: String, category: NeedKind) async -> Bool {
        await attempt {
            try await self.db.rpc(
                "log_surprise_act", params: ["p_title": title, "p_category": category.rawValue]
            ).execute()
        }
    }

    @discardableResult
    func awardSurprise(_ task: TaskItem, points: Int, note: String?) async -> Bool {
        await attempt {
            try await self.db.rpc(
                "award_surprise",
                params: [
                    "p_task": AnyJSON.string(task.id.uuidString),
                    "p_points": .integer(points),
                    "p_note": note.flatMap { $0.isEmpty ? nil : AnyJSON.string($0) } ?? .null,
                ]
            ).execute()
        }
    }

    /// A one-off special task. Either person can add one; the keeper is told about the caretaker's.
    @discardableResult
    func addSpecialTask(title: String, category: NeedKind, points: Int, due: Date) async -> Bool {
        guard let household else { return false }
        let task = NewTask(
            householdId: household.id, kind: .special, title: title, category: category, points: points,
            dueDay: Day.string(due), dueAt: due)
        return await attempt { try await self.db.from("tasks").insert(task).execute() }
    }

    /// A special task can be changed, by either person, until it is finished.
    func canEdit(_ task: TaskItem) -> Bool {
        task.kind == .special && task.status == .open && !task.rewarded
    }

    @discardableResult
    func update(_ task: TaskItem, title: String, category: NeedKind, points: Int, due: Date) async -> Bool {
        let changes = TaskChanges(
            title: title, category: category, points: points, dueDay: Day.string(due), dueAt: due)
        return await attempt {
            try await self.db.from("tasks").update(changes).eq("id", value: task.id).execute()
        }
    }

    @discardableResult
    func delete(_ task: TaskItem) async -> Bool {
        await attempt { try await self.db.from("tasks").delete().eq("id", value: task.id).execute() }
    }

    // MARK: - Photo proof

    /// Shrinks the picture, uploads it to the household's folder and attaches it to the task.
    @discardableResult
    func attachPhoto(_ image: UIImage, to task: TaskItem) async -> Bool {
        guard let household else { return false }
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1280 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format)
            .jpegData(withCompressionQuality: 0.7) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // Postgres writes UUIDs in lower case, and the storage rule compares folder names as text.
        let path = "\(household.id.uuidString.lowercased())/\(task.id.uuidString.lowercased())-\(Int(Date.now.timeIntervalSince1970)).jpg"
        return await attempt {
            try await self.db.storage.from("proofs").upload(
                path, data: data, options: FileOptions(contentType: "image/jpeg"))
            try await self.db.rpc("attach_photo", params: ["p_task": task.id.uuidString, "p_path": path]).execute()
        }
    }

    /// A short-lived link to a task's photo.
    func photoURL(for task: TaskItem) async -> URL? {
        guard let path = task.photoPath else { return nil }
        return try? await db.storage.from("proofs").createSignedURL(path: path, expiresIn: 3600)
    }

    // MARK: - Chores (either person adds, edits, pauses or removes; the keeper is told what the caretaker does)

    /// The routine chore that put this task on the list, if it is still there.
    func chore(behind task: TaskItem) -> Chore? {
        guard task.kind == .chore, let id = task.choreId else { return nil }
        return chores.first { $0.id == id }
    }

    @discardableResult
    func addChore(_ chore: NewChore) async -> Bool {
        await attempt { try await self.db.from("chores").insert(chore).execute() }
    }

    @discardableResult
    func update(_ chore: Chore) async -> Bool {
        await attempt {
            try await self.db.from("chores").update(chore).eq("id", value: chore.id).execute()
        }
    }

    /// Moves chores within one need's group in the Routine list, as dragged there.
    /// The list moves at once; if saving fails it goes back to how it was.
    func moveChores(in category: NeedKind, from source: IndexSet, to destination: Int) async {
        let before = chores
        var group = chores.filter { $0.category == category }
        let picked = source.map { group[$0] }
        for index in source.sorted(by: >) { group.remove(at: index) }
        group.insert(contentsOf: picked, at: destination - source.filter { $0 < destination }.count)
        // Every other group keeps its place; this one's chores swap among the slots they held.
        var slots = group.makeIterator()
        var moved = chores.map { $0.category == category ? slots.next()! : $0 }
        for index in moved.indices { moved[index].position = index }
        chores = moved
        let ids = moved.map(\.id)
        let saved = await attempt(refresh: false) {
            try await self.db.rpc("reorder_chores", params: ["p_chores": ids]).execute()
        }
        if !saved { chores = before }
    }

    @discardableResult
    func delete(_ chore: Chore) async -> Bool {
        await attempt { try await self.db.from("chores").delete().eq("id", value: chore.id).execute() }
    }

    func addStarterChores() async {
        guard let household else { return }
        func chore(_ title: String, _ category: NeedKind, _ points: Int, _ days: [Int]? = nil) -> NewChore {
            NewChore(
                householdId: household.id, title: title, category: category, points: points,
                recurrence: days == nil ? .daily : .weekly, weekdays: days ?? [], dueDate: nil,
                dueTime: "21:00")
        }
        let starters = [
            chore("Do the dishes", .fed, 10),
            chore("Make the bed", .cozy, 5),
            chore("Tidy the living room", .cozy, 10),
            chore("Take out the trash", .fresh, 5, [1, 4]),
            chore("Laundry", .fresh, 15, [6]),
            chore("Water the plants", .garden, 5, [0, 3]),
        ]
        await attempt { try await self.db.from("chores").insert(starters).execute() }
    }

    // MARK: - Rewards (a gallery: hearts only count up, and a reward unlocks every 1,000 and at each evolution)

    /// Hearts earned, ever. They are never spent.
    var hearts: Int { farm?.hearts ?? 0 }
    static let heartsPerReward = 1000

    /// Rewards she has not picked yet.
    var unlockedGifts: [Gift] { gifts.filter { $0.status == .unlocked } }
    /// Picked, but not given yet.
    var pendingGifts: [Gift] { gifts.filter { $0.status == .pending } }
    var completedGifts: [Gift] {
        gifts.filter { $0.status == .completed }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }
    /// Rewards that still need something from the keeper.
    var giftsToGive: Int { unlockedGifts.count + pendingGifts.count }

    /// The next few rewards still to unlock: the next heart milestones and the next evolution.
    var upcomingGifts: [UpcomingGift] {
        let next = (hearts / Self.heartsPerReward + 1) * Self.heartsPerReward
        var upcoming = (0..<3).map { step -> UpcomingGift in
            let at = next + step * Self.heartsPerReward
            return UpcomingGift(source: .hearts, threshold: at, detail: "\((at - hearts).formatted()) hearts to go")
        }
        if let farm, let stage = Stage(rawValue: farm.stage)?.next {
            let need = stage.requirement
            var parts: [String] = []
            let specials = need.specials - farm.specialsDone
            if specials > 0 { parts.append("\(specials) more special task\(specials == 1 ? "" : "s")") }
            if farm.level < need.level { parts.append("level \(need.level)") }
            upcoming.insert(
                UpcomingGift(
                    source: .stage, threshold: stage.rawValue,
                    detail: parts.isEmpty ? "Any moment now" : parts.joined(separator: " and ")),
                at: 0)
        }
        return upcoming
    }

    struct UpcomingGift: Identifiable {
        let source: Gift.Source
        let threshold: Int
        let detail: String
        var id: String { "\(source.rawValue)-\(threshold)" }
        var milestone: String { Gift.milestone(source, threshold) }
    }

    /// The keeper picks, fills in or edits a reward. With `complete`, it is given.
    /// A picture is uploaded to the household's folder first.
    @discardableResult
    func save(
        _ gift: Gift, kind: Gift.Kind, title: String, message: String, image: UIImage?, keepImage: Bool,
        complete: Bool
    ) async -> Bool {
        guard let household else { return false }
        return await attempt {
            var path = kind == .message ? nil : (keepImage ? gift.imagePath : nil)
            if kind != .message, let image, let data = Self.jpeg(image, longest: 1600) {
                let name = "\(household.id.uuidString.lowercased())/\(gift.id.uuidString.lowercased())-\(Int(Date.now.timeIntervalSince1970)).jpg"
                try await self.db.storage.from("gifts").upload(
                    name, data: data, options: FileOptions(contentType: "image/jpeg"))
                path = name
            }
            try await self.db.rpc(
                "save_gift",
                params: [
                    "p_gift": AnyJSON.string(gift.id.uuidString),
                    "p_kind": .string(kind.rawValue),
                    "p_title": .string(title),
                    "p_message": kind == .message ? .string(message) : .null,
                    "p_image_path": path.map { AnyJSON.string($0) } ?? .null,
                    "p_complete": .bool(complete),
                ]
            ).execute()
        }
    }

    /// A short-lived link to a reward's photo or doodle.
    func imageURL(for gift: Gift) async -> URL? {
        guard let path = gift.imagePath else { return nil }
        return try? await db.storage.from("gifts").createSignedURL(path: path, expiresIn: 3600)
    }

    static func jpeg(_ image: UIImage, longest limit: CGFloat) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, limit / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.75) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Little things

    @discardableResult
    func sendLove(_ message: String) async -> Bool {
        await attempt(refresh: false) {
            try await self.db.rpc("send_love", params: ["p_message": message]).execute()
        }
    }

    /// The keeper says how she is feeling. The caretaker's phone hears about it.
    @discardableResult
    func setHappiness(_ happiness: Happiness, note: String) async -> Bool {
        await attempt {
            try await self.db.rpc(
                "set_happiness",
                params: ["p_level": AnyJSON.integer(happiness.rawValue), "p_note": .string(note)]
            ).execute()
        }
    }

    func equip(_ unlock: Unlock) async {
        var equipped = farm?.equipped ?? [:]
        if equipped[unlock.slot.rawValue] == unlock.id {
            equipped[unlock.slot.rawValue] = nil
        } else {
            equipped[unlock.slot.rawValue] = unlock.id
        }
        await attempt {
            try await self.db.rpc("set_equipped", params: ["p_equipped": equipped]).execute()
        }
    }

    // MARK: - Notifications and widget

    /// Ask for permission once, then register this phone's token with the backend.
    private func enablePush() async {
        #if DEBUG
            // Keep the permission prompt out of automated screenshots and UI tests.
            if ProcessInfo.processInfo.environment["MIKA_EMAIL"] != nil { return }
        #endif
        AppDelegate.onDeviceToken = { [weak self] token in
            Task { await self?.register(deviceToken: token) }
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    private func register(deviceToken: String) async {
        #if DEBUG
            let environment = "sandbox"
        #else
            let environment = "production"
        #endif
        _ = try? await db.rpc(
            "register_push_token", params: ["p_token": deviceToken, "p_environment": environment]
        ).execute()
    }

    func save(_ prefs: NotificationPrefs) async {
        guard let profile else { return }
        notificationPrefs = prefs
        await attempt(refresh: false) {
            try await self.db.from("notification_prefs").update(prefs).eq("user_id", value: profile.id).execute()
        }
    }

    private func saveWidgetSnapshot() {
        guard let farm else { return }
        let snapshot = WidgetSnapshot(
            name: farm.name, stage: farm.stage,
            needs: [
                "cozy": farm.cozy, "fed": farm.fed, "fresh": farm.fresh, "garden": farm.garden,
                "together": farm.together,
            ],
            needsUpdatedAt: farm.needsUpdatedAt, streak: farm.streak, hearts: farm.hearts,
            openTasks: openCount,
            look: "\(farm.stage)-\(farm.equipped["outfit"] ?? "")-\(farm.equipped["charm"] ?? "")")
        guard snapshot != WidgetSnapshot.load() else { return }
        // The widget cannot build Ita's picture itself, so hand it the finished sprite.
        if let url = WidgetSnapshot.spriteURL {
            let sprite = MikaSprite.image(.init(stage: farm.stageValue, equipped: farm.equipped))
            try? sprite.pngData()?.write(to: url)
        }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Plumbing

    @discardableResult
    private func attempt(refresh: Bool = true, _ work: @escaping () async throws -> Void) async -> Bool {
        do {
            try await work()
            if refresh { await self.refresh() }
            return true
        } catch {
            errorMessage = Self.describe(error)
            return false
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? PostgrestError { return error.message }
        if let error = error as? AuthError { return error.message }
        return error.localizedDescription
    }
}
