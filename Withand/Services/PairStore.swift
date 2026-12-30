import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import Foundation
import Observation
import UserNotifications

/// An event in the pair's shared calendar (Firestore: pairs/{pairId}/events/{id}).
struct SharedEvent: Identifiable, Equatable {
    let id: String
    var draft: EventDraft
}

/// Something one of the two did, shown under 「お知らせ」 (pairs/{pairId}/activity).
struct PairActivity: Identifiable, Equatable {
    enum Kind: String {
        case added, updated, deleted, meetProposed, meetConfirmed, meetCancelled
    }

    let id: String
    let by: String
    let kind: Kind
    let title: String
    let day: String
    let at: Date?
}

/// Each day's hearts once paired: mine, the partner's, or both (= 会う日).
enum MeetState {
    case none, mine, theirs, both
}

/// The two-person side of the app, on Firebase: anonymous sign-in, pairing by a 6-digit code,
/// the shared events, the hearts and the activity feed. No push (no Apple Developer Program):
/// news shows in the app, and as local notifications from background refresh.
@MainActor
@Observable
final class PairStore {
    static let shared = PairStore()

    /// GoogleService-Info.plist is bundled only when the build had it (see docs/FIREBASE_SETUP.md).
    static var isConfigured: Bool {
        Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
    }

    enum Status: Equatable {
        case unconfigured, signingIn, ready, failed(String)
    }

    private(set) var status: Status = .unconfigured
    private(set) var uid: String?
    private(set) var pairID: String?
    private(set) var members: [String] = []
    private(set) var names: [String: String] = [:]
    private(set) var events: [SharedEvent] = []
    /// Bumped on every change to `events`, so the calendar rebuilds its stand-in events once per change.
    private(set) var eventsRevision = 0
    /// yyyy-MM-dd → who put a heart on it.
    private(set) var meetVotes: [String: Set<String>] = [:]
    private(set) var activity: [PairActivity] = []
    private(set) var invite: (code: String, expires: Date)?
    /// The latest news from the partner while the app is open; clears itself.
    private(set) var banner: PairActivity?
    var myName: String = UserDefaults.standard.string(forKey: Keys.myName) ?? ""
    /// Set from the scene phase: news becomes a local notification while the app is in the background.
    var isActive = true

    private var lastSeen: Date {
        didSet { UserDefaults.standard.set(lastSeen.timeIntervalSince1970, forKey: Keys.lastSeen) }
    }

    private var lastNotified: Date {
        didSet { UserDefaults.standard.set(lastNotified.timeIntervalSince1970, forKey: Keys.lastNotified) }
    }

    /// Which of the pair's parts have arrived since launch; until all have, empty lists mean "not known yet".
    private var arrived: Set<String> = []
    private static let parts: Set<String> = ["pair", "events", "meetDays"]
    /// True when what's here can be trusted, including "not in a pair" and "Firebase isn't set up".
    var isLoaded: Bool { !Self.isConfigured || arrived == Self.parts }

    @ObservationIgnored private var userListener: ListenerRegistration?
    @ObservationIgnored private var pairListeners: [ListenerRegistration] = []
    @ObservationIgnored private var started = false

    private enum Keys {
        static let myName = "pairMyName"
        static let lastSeen = "pairLastSeen"
        static let lastNotified = "pairLastNotified"
    }

    private init() {
        let seen = UserDefaults.standard.double(forKey: Keys.lastSeen)
        lastSeen = seen > 0 ? Date(timeIntervalSince1970: seen) : .now
        let notified = UserDefaults.standard.double(forKey: Keys.lastNotified)
        lastNotified = notified > 0 ? Date(timeIntervalSince1970: notified) : .now
    }

    private var db: Firestore { Firestore.firestore() }

    // MARK: State

    var isPaired: Bool { pairID != nil && members.count == 2 }
    var partnerID: String? { members.first { $0 != uid } }
    var partnerName: String { partnerID.flatMap { names[$0] }.flatMap { $0.isEmpty ? nil : $0 } ?? "相手" }

    var unreadCount: Int {
        activity.filter { $0.by != uid && ($0.at ?? .now) > lastSeen }.count
    }

    func isUnread(_ item: PairActivity) -> Bool {
        item.by != uid && (item.at ?? .now) > lastSeen
    }

    func markSeen() {
        lastSeen = .now
    }

    func name(of uid: String) -> String {
        if uid == self.uid { return "あなた" }
        return names[uid].flatMap { $0.isEmpty ? nil : $0 } ?? "相手"
    }

    // MARK: Start

    func start() async {
        guard Self.isConfigured, !started else { return }
        started = true
        status = .signingIn
        do {
            let user: User
            if let current = Auth.auth().currentUser {
                user = current
            } else {
                user = try await Auth.auth().signInAnonymously().user
            }
            uid = user.uid
            status = .ready
            listenToUser(user.uid)
        } catch {
            started = false
            status = .failed(error.localizedDescription)
        }
    }

    private func listenToUser(_ uid: String) {
        userListener?.remove()
        userListener = db.collection("users").document(uid).addSnapshotListener { [weak self] snapshot, _ in
            let pairID = snapshot?.data()?["pairId"] as? String
            let known = snapshot != nil
            Task { @MainActor in
                self?.attach(pairID: pairID)
                if known, pairID == nil { self?.arrived = Self.parts }
            }
        }
    }

    private func attach(pairID: String?) {
        guard pairID != self.pairID else { return }
        pairListeners.forEach { $0.remove() }
        pairListeners = []
        self.pairID = pairID
        arrived = []
        members = []
        names = [:]
        events = []
        eventsRevision += 1
        meetVotes = [:]
        activity = []
        guard let pairID else { return }
        let pair = db.collection("pairs").document(pairID)

        pairListeners.append(pair.addSnapshotListener { [weak self] snapshot, _ in
            let data = snapshot?.data() ?? [:]
            let members = data["members"] as? [String] ?? []
            let names = data["names"] as? [String: String] ?? [:]
            Task { @MainActor in
                guard let self, self.pairID == pairID else { return }
                self.members = members
                self.names = names
                self.arrived.insert("pair")
                if members.count == 2 { self.invite = nil }
            }
        })

        pairListeners.append(pair.collection("events").addSnapshotListener { [weak self] snapshot, _ in
            let list = (snapshot?.documents ?? []).compactMap { Self.sharedEvent(id: $0.documentID, data: $0.data()) }
            Task { @MainActor in
                guard let self, self.pairID == pairID else { return }
                self.events = list
                self.arrived.insert("events")
                self.eventsRevision += 1
            }
        })

        pairListeners.append(pair.collection("meetDays").addSnapshotListener { [weak self] snapshot, _ in
            var votes: [String: Set<String>] = [:]
            for document in snapshot?.documents ?? [] {
                let map = document.data()["votes"] as? [String: Bool] ?? [:]
                let who = Set(map.filter(\.value).keys)
                if !who.isEmpty { votes[document.documentID] = who }
            }
            Task { @MainActor in
                guard let self, self.pairID == pairID else { return }
                self.meetVotes = votes
                self.arrived.insert("meetDays")
            }
        })

        pairListeners.append(
            pair.collection("activity").order(by: "at", descending: true).limit(to: 60)
                .addSnapshotListener { [weak self] snapshot, _ in
                    let items = (snapshot?.documents ?? []).compactMap { Self.activity(id: $0.documentID, data: $0.data()) }
                    let added = (snapshot?.documentChanges ?? [])
                        .filter { $0.type == .added }
                        .compactMap { Self.activity(id: $0.document.documentID, data: $0.document.data()) }
                    Task { @MainActor in
                        guard let self, self.pairID == pairID else { return }
                        self.activity = items
                        self.announce(added)
                    }
                }
        )
    }

    /// News from the partner that hasn't been told yet: a banner in the app, a local notification outside it.
    private func announce(_ items: [PairActivity]) {
        let fresh = items
            .filter { $0.by != uid && ($0.at ?? .now) > lastNotified }
            .sorted { ($0.at ?? .now) < ($1.at ?? .now) }
        guard let latest = fresh.last else { return }
        lastNotified = latest.at ?? .now
        if isActive {
            showBanner(latest)
        } else {
            for item in fresh { Self.postNotification(message(for: item)) }
        }
    }

    private func showBanner(_ item: PairActivity) {
        banner = item
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if banner?.id == item.id { banner = nil }
        }
    }

    func dismissBanner() {
        banner = nil
    }

    // MARK: Pairing

    func updateName(_ name: String) {
        myName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(myName, forKey: Keys.myName)
        guard let uid, let pairID else { return }
        db.collection("pairs").document(pairID).updateData(["names.\(uid)": myName])
    }

    /// A pair of one (just me) and a 6-digit code for the partner, valid for 24 hours.
    func createInvite() async throws {
        guard let uid else { throw AppError(message: "サインインが完了していません。") }
        let pairID: String
        if let current = self.pairID, members.count < 2 {
            pairID = current
        } else {
            let pair = db.collection("pairs").document()
            try await pair.setData([
                "members": [uid],
                "names": [uid: myName],
                "createdAt": FieldValue.serverTimestamp(),
            ])
            try await db.collection("users").document(uid).setData(["pairId": pair.documentID], merge: true)
            pairID = pair.documentID
        }
        let expires = Date.now.addingTimeInterval(24 * 3600)
        for _ in 0..<5 {
            let code = String(format: "%06d", Int.random(in: 0...999_999))
            do {
                // The rules refuse to overwrite an existing code, so a clash just tries another.
                try await db.collection("invites").document(code).setData([
                    "pairId": pairID,
                    "createdBy": uid,
                    "expiresAt": Timestamp(date: expires),
                ])
                invite = (code, expires)
                return
            } catch {
                continue
            }
        }
        throw AppError(message: "招待コードを発行できませんでした。もう一度お試しください。")
    }

    /// Joins the partner's pair with their code; hearts made before pairing come along as mine.
    func join(code: String, localHearts: [String]) async throws {
        guard let uid else { throw AppError(message: "サインインが完了していません。") }
        let code = code.filter(\.isNumber)
        guard code.count == 6 else { throw AppError(message: "6桁のコードを入力してください。") }
        let snapshot = try await db.collection("invites").document(code).getDocument()
        guard let data = snapshot.data(),
              let pairID = data["pairId"] as? String,
              let expires = (data["expiresAt"] as? Timestamp)?.dateValue(), expires > .now
        else { throw AppError(message: "コードが見つからないか、有効期限が切れています。") }
        guard pairID != self.pairID else { throw AppError(message: "自分で発行したコードです。") }

        let old = self.pairID
        try await db.collection("pairs").document(pairID).updateData([
            "members": FieldValue.arrayUnion([uid]),
            "names.\(uid)": myName,
            "joinCode": code,
        ])
        try await db.collection("users").document(uid).setData(["pairId": pairID], merge: true)
        try? await db.collection("invites").document(code).delete()
        if let old {
            try? await db.collection("pairs").document(old).updateData(["members": FieldValue.arrayRemove([uid])])
        }
        let days = db.collection("pairs").document(pairID).collection("meetDays")
        for day in localHearts {
            try? await days.document(day).setData(["votes": [uid: true]], merge: true)
        }
        invite = nil
        Self.requestNotificationPermission()
    }

    func leave() async throws {
        guard let uid, let pairID else { return }
        try await db.collection("pairs").document(pairID).updateData(["members": FieldValue.arrayRemove([uid])])
        try await db.collection("users").document(uid).updateData(["pairId": FieldValue.delete()])
        invite = nil
    }

    // MARK: Shared events

    private var eventsRef: CollectionReference? {
        pairID.map { db.collection("pairs").document($0).collection("events") }
    }

    private func fields(_ draft: EventDraft) -> [String: Any] {
        [
            "title": draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            "isAllDay": draft.isAllDay,
            "start": Timestamp(date: draft.start),
            "end": Timestamp(date: max(draft.start, draft.end)),
            "location": draft.location,
            "url": draft.url,
            "notes": draft.notes,
            "updatedBy": uid ?? "",
            "updatedAt": FieldValue.serverTimestamp(),
        ]
    }

    /// Writes go to Firestore's local cache at once (and to the server when online), so these don't wait.
    @discardableResult
    func createEvent(_ draft: EventDraft) -> String? {
        guard let ref = eventsRef?.document() else { return nil }
        ref.setData(fields(draft))
        log(.added, title: draft.title, day: draft.start)
        return ref.documentID
    }

    func updateEvent(_ id: String, _ draft: EventDraft) {
        eventsRef?.document(id).setData(fields(draft))
        log(.updated, title: draft.title, day: draft.start)
    }

    func moveEvent(_ id: String, start: Date, end: Date, title: String) {
        eventsRef?.document(id).updateData([
            "start": Timestamp(date: start),
            "end": Timestamp(date: end),
            "updatedBy": uid ?? "",
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        log(.updated, title: title, day: start)
    }

    func deleteEvent(_ id: String, title: String, day: Date) {
        eventsRef?.document(id).delete()
        log(.deleted, title: title, day: day)
    }

    private nonisolated static func sharedEvent(id: String, data: [String: Any]) -> SharedEvent? {
        guard let start = (data["start"] as? Timestamp)?.dateValue(),
              let end = (data["end"] as? Timestamp)?.dateValue()
        else { return nil }
        var draft = EventDraft(day: start)
        draft.title = data["title"] as? String ?? ""
        draft.isAllDay = data["isAllDay"] as? Bool ?? false
        draft.start = start
        draft.end = end
        draft.location = data["location"] as? String ?? ""
        draft.url = data["url"] as? String ?? ""
        draft.notes = data["notes"] as? String ?? ""
        draft.isShared = true
        return SharedEvent(id: id, draft: draft)
    }

    // MARK: Hearts

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = CalendarMath.calendar
        formatter.timeZone = CalendarMath.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func meetState(_ key: String) -> MeetState {
        let who = meetVotes[key] ?? []
        let mine = uid.map { who.contains($0) } ?? false
        let theirs = who.contains { $0 != uid }
        switch (mine, theirs) {
        case (true, true): return .both
        case (true, false): return .mine
        case (false, true): return .theirs
        case (false, false): return .none
        }
    }

    func toggleMeet(_ key: String) {
        guard let uid, let pairID else { return }
        let ref = db.collection("pairs").document(pairID).collection("meetDays").document(key)
        let before = meetState(key)
        var who = meetVotes[key] ?? []
        let day = Self.dayFormatter.date(from: key) ?? .now
        if who.contains(uid) {
            who.remove(uid)
            ref.updateData(["votes.\(uid)": FieldValue.delete()])
            if before == .both { log(.meetCancelled, title: "", day: day) }
        } else {
            who.insert(uid)
            ref.setData(["votes": [uid: true]], merge: true)
            log(before == .theirs ? .meetConfirmed : .meetProposed, title: "", day: day)
        }
        // Show it right away; the listener confirms it.
        meetVotes[key] = who.isEmpty ? nil : who
    }

    // MARK: Activity

    private func log(_ kind: PairActivity.Kind, title: String, day: Date) {
        guard let uid, let pairID else { return }
        db.collection("pairs").document(pairID).collection("activity").addDocument(data: [
            "by": uid,
            "kind": kind.rawValue,
            "title": title,
            "day": Self.dayFormatter.string(from: day),
            "at": FieldValue.serverTimestamp(),
        ])
    }

    private nonisolated static func activity(id: String, data: [String: Any]) -> PairActivity? {
        guard let by = data["by"] as? String,
              let kind = (data["kind"] as? String).flatMap(PairActivity.Kind.init(rawValue:))
        else { return nil }
        return PairActivity(
            id: id, by: by, kind: kind,
            title: data["title"] as? String ?? "",
            day: data["day"] as? String ?? "",
            at: (data["at"] as? Timestamp)?.dateValue()
        )
    }

    func message(for item: PairActivity) -> String {
        let who = name(of: item.by)
        let day = Self.dayFormatter.date(from: item.day).map(Fmt.shortDate) ?? item.day
        let title = item.title.isEmpty ? "新規予定" : item.title
        switch item.kind {
        case .added: return "\(who)が予定を追加：\(title)（\(day)）"
        case .updated: return "\(who)が予定を変更：\(title)（\(day)）"
        case .deleted: return "\(who)が予定を削除：\(title)（\(day)）"
        case .meetProposed: return "\(who)が\(day)に会いたいそうです"
        case .meetConfirmed: return "\(day)が会う日に決まりました"
        case .meetCancelled: return "\(who)が\(day)の会う日を取り消しました"
        }
    }

    // MARK: Background refresh

    /// For BGAppRefreshTask: fetch the latest activity once and notify what's new.
    func refreshInBackground() async {
        await start()
        // Launched in the background, the listeners need a moment to bring in the pair.
        for _ in 0..<40 where !isLoaded { try? await Task.sleep(for: .milliseconds(250)) }
        WidgetBridge.publish(pair: self)
        guard let pairID else { return }
        let snapshot = try? await db.collection("pairs").document(pairID).collection("activity")
            .order(by: "at", descending: true).limit(to: 20).getDocuments()
        let items = (snapshot?.documents ?? []).compactMap { Self.activity(id: $0.documentID, data: $0.data()) }
        let wasActive = isActive
        isActive = false
        announce(items)
        isActive = wasActive
    }

    // MARK: Local notifications

    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private static func postNotification(_ body: String) {
        let content = UNMutableNotificationContent()
        content.title = "ふたりのカレンダー"
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
