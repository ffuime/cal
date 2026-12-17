import EventKit
import SwiftUI

enum CalendarAccess {
    case undetermined, granted, denied
}

/// Apple's calendar database is the source of truth; this wraps EventKit for the views.
@MainActor
@Observable
final class CalendarStore {
    @ObservationIgnored let eventStore = EKEventStore()

    private(set) var status = EKEventStore.authorizationStatus(for: .event)
    private(set) var calendars: [EKCalendar] = []
    /// Bumped on every change to the database; views that fetch events read it so they refresh.
    private(set) var revision = 0

    /// What the last delete removed, kept so the toast can put it back.
    struct DeletedEvent: Identifiable {
        let id = UUID()
        let draft: EventDraft
    }

    private(set) var lastDeleted: DeletedEvent?

    /// Apple's calendar changed outside this app (another app, another device): the calendar keeps
    /// what it showed until 「カレンダーをインポート」 is pressed.
    private(set) var hasExternalChanges = false

    /// The pair's shared calendar; its events are merged into the grid and the lists.
    @ObservationIgnored var pair: PairStore?

    var hiddenCalendarIDs: Set<String> {
        didSet {
            AppGroup.defaults.set(Array(hiddenCalendarIDs), forKey: SettingsKey.hiddenCalendars)
            invalidate()
        }
    }

    /// Empty means "detect automatically".
    var holidayCalendarID: String {
        didSet {
            AppGroup.defaults.set(holidayCalendarID, forKey: SettingsKey.holidayCalendar)
            invalidate()
        }
    }

    /// Empty means the system default calendar.
    var defaultCalendarID: String {
        didSet { AppGroup.defaults.set(defaultCalendarID, forKey: SettingsKey.defaultCalendar) }
    }

    @ObservationIgnored private var eventCache: [String: [EKEvent]] = [:]
    @ObservationIgnored private var holidayCache: [String: Set<Date>] = [:]
    @ObservationIgnored private var historyCache: [EKEvent]?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// When this app last wrote to EventKit; the change notification that follows is its own.
    @ObservationIgnored private var lastOwnWrite = Date.distantPast
    @ObservationIgnored private var sharedCache: (revision: Int, events: [EKEvent]) = (-1, [])
    @ObservationIgnored private var sharedCalendarCache: EKCalendar?

    /// An unsaved calendar that only gives shared events their name and color.
    private var sharedCalendar: EKCalendar {
        if let sharedCalendarCache { return sharedCalendarCache }
        let calendar = EKCalendar(for: .event, eventStore: eventStore)
        calendar.title = "ふたりの予定"
        calendar.cgColor = UIColor(hex: 0x128C43).cgColor
        sharedCalendarCache = calendar
        return calendar
    }

    init() {
        AppGroup.migrate()
        let defaults = AppGroup.defaults
        hiddenCalendarIDs = Set(defaults.stringArray(forKey: SettingsKey.hiddenCalendars) ?? [])
        holidayCalendarID = defaults.string(forKey: SettingsKey.holidayCalendar) ?? ""
        defaultCalendarID = defaults.string(forKey: SettingsKey.defaultCalendar) ?? ""
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.eventStoreChanged() }
        }
        if access == .granted { reload() }
    }

    // MARK: Access

    var access: CalendarAccess {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    func requestAccess() async {
        _ = try? await eventStore.requestFullAccessToEvents()
        refreshStatus()
    }

    /// On returning to the app. Only a fresh grant loads; other changes wait for the import button.
    func refreshStatus() {
        let before = access
        status = EKEventStore.authorizationStatus(for: .event)
        if access == .granted, before != .granted { reload() }
    }

    private func eventStoreChanged() {
        if Date.now.timeIntervalSince(lastOwnWrite) < 3 {
            reload()
        } else {
            hasExternalChanges = true
        }
    }

    /// 「カレンダーをインポート」: take in what changed in Apple's calendar.
    func importChanges() {
        reload()
    }

    private func markOwnWrite() {
        lastOwnWrite = .now
    }

    var canShare: Bool { pair?.isPaired == true }

    func reload() {
        hasExternalChanges = false
        calendars = eventStore.calendars(for: .event).sorted {
            ($0.source.title, $0.title) < ($1.source.title, $1.title)
        }
        invalidate()
    }

    private func invalidate() {
        eventCache.removeAll()
        holidayCache.removeAll()
        historyCache = nil
        revision += 1
    }

    // MARK: Calendars

    var holidayCalendar: EKCalendar? {
        if !holidayCalendarID.isEmpty, let chosen = calendar(id: holidayCalendarID) { return chosen }
        return calendars.first { $0.title.contains("祝日") }
            ?? calendars.first { $0.type == .subscription && $0.title.localizedCaseInsensitiveContains("holiday") }
    }

    /// Calendars whose events appear in the grid and list (the holiday calendar only colors dates).
    var visibleCalendars: [EKCalendar] {
        let holidayID = holidayCalendar?.calendarIdentifier
        return calendars.filter {
            $0.calendarIdentifier != holidayID && !hiddenCalendarIDs.contains($0.calendarIdentifier)
        }
    }

    var displayableCalendars: [EKCalendar] {
        let holidayID = holidayCalendar?.calendarIdentifier
        return calendars.filter { $0.calendarIdentifier != holidayID }
    }

    var writableCalendars: [EKCalendar] {
        displayableCalendars.filter(\.allowsContentModifications)
    }

    var defaultCalendar: EKCalendar? {
        writableCalendars.first { $0.calendarIdentifier == defaultCalendarID }
            ?? eventStore.defaultCalendarForNewEvents
            ?? writableCalendars.first
    }

    func calendar(id: String?) -> EKCalendar? {
        guard let id else { return nil }
        return calendars.first { $0.calendarIdentifier == id }
    }

    struct CalendarGroup: Identifiable {
        let source: String
        let calendars: [EKCalendar]

        var id: String { source }
    }

    /// Groups calendars by account, keeping the account order.
    func grouped(_ list: [EKCalendar]) -> [CalendarGroup] {
        var order: [String] = []
        var groups: [String: [EKCalendar]] = [:]
        for calendar in list {
            let title = calendar.source.title
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(calendar)
        }
        return order.map { CalendarGroup(source: $0, calendars: groups[$0] ?? []) }
    }

    /// Calendars the user can remove (not subscriptions, birthdays or the account's locked calendars).
    func canDelete(_ calendar: EKCalendar) -> Bool {
        calendar.allowsContentModifications && !calendar.isImmutable && calendar.type != .subscription && calendar.type != .birthday
    }

    func deleteCalendar(_ calendar: EKCalendar) throws {
        markOwnWrite()
        try eventStore.removeCalendar(calendar, commit: true)
        if hiddenCalendarIDs.contains(calendar.calendarIdentifier) { hiddenCalendarIDs.remove(calendar.calendarIdentifier) }
        reload()
    }

    /// Calendars whose name and color can change (not subscriptions or birthdays).
    func canEdit(_ calendar: EKCalendar) -> Bool {
        !calendar.isImmutable && calendar.type != .subscription && calendar.type != .birthday
    }

    func updateCalendar(_ calendar: EKCalendar, title: String, color: UIColor) throws {
        calendar.title = title
        calendar.cgColor = color.cgColor
        markOwnWrite()
        try eventStore.saveCalendar(calendar, commit: true)
        reload()
    }

    func createCalendar(title: String, color: UIColor) throws -> EKCalendar {
        let calendar = EKCalendar(for: .event, eventStore: eventStore)
        calendar.title = title
        calendar.cgColor = color.cgColor
        guard let source = eventStore.defaultCalendarForNewEvents?.source
            ?? eventStore.sources.first(where: { $0.sourceType == .calDAV })
            ?? eventStore.sources.first(where: { $0.sourceType == .local })
        else { throw AppError(message: "カレンダーを追加できるアカウントが見つかりません。") }
        calendar.source = source
        markOwnWrite()
        try eventStore.saveCalendar(calendar, commit: true)
        reload()
        return calendar
    }

    // MARK: Events

    /// Events of visible calendars overlapping [start, end), in start order.
    func events(from start: Date, to end: Date) -> [EKEvent] {
        let shared = sharedEvents().filter { $0.startDate < end && $0.endDate > start }
        let own = appleEvents(from: start, to: end)
        guard !shared.isEmpty else { return own }
        return (own + shared).sorted { $0.startDate < $1.startDate }
    }

    private func appleEvents(from start: Date, to end: Date) -> [EKEvent] {
        _ = revision
        let key = "\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)"
        if let cached = eventCache[key] { return cached }
        let list = visibleCalendars
        guard !list.isEmpty else { return [] }
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: list)
        let result = eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        eventCache[key] = result
        return result
    }

    /// In-memory EKEvents standing in for the pair's shared events, rebuilt once per change.
    private func sharedEvents() -> [EKEvent] {
        guard let pair, pair.isPaired else { return [] }
        let revision = pair.eventsRevision
        if sharedCache.revision == revision { return sharedCache.events }
        let list = pair.events.map(makeShared)
        sharedCache = (revision, list)
        return list
    }

    private func makeShared(_ item: SharedEvent) -> EKEvent {
        makeShared(id: item.id, draft: item.draft)
    }

    private func makeShared(id: String, draft: EventDraft) -> EKEvent {
        let event = EKEvent(eventStore: eventStore)
        var plain = draft
        plain.recurrence = Recurrence()
        plain.apply(to: event, calendar: sharedCalendar)
        event.sharedID = id
        return event
    }

    /// Start-of-day dates in [start, end) that have a holiday.
    func holidays(from start: Date, to end: Date) -> Set<Date> {
        _ = revision
        guard let holidayCalendar else { return [] }
        let key = "\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)"
        if let cached = holidayCache[key] { return cached }
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: [holidayCalendar])
        var days = Set<Date>()
        for event in eventStore.events(matching: predicate) {
            var day = CalendarMath.startOfDay(event.startDate)
            repeat {
                days.insert(day)
                day = CalendarMath.addDays(1, to: day)
            } while day < event.endDate
        }
        holidayCache[key] = days
        return days
    }

    /// The holiday's name on `day`, e.g. 「文化の日」.
    func holidayName(on day: Date) -> String? {
        _ = revision
        guard let holidayCalendar else { return nil }
        let start = CalendarMath.startOfDay(day)
        let predicate = eventStore.predicateForEvents(withStart: start, end: CalendarMath.addDays(1, to: start), calendars: [holidayCalendar])
        return eventStore.events(matching: predicate).compactMap(\.title).first
    }

    /// EventKit caps a predicate at four years, so long ranges are fetched a year at a time.
    private func fetch(from start: Date, to end: Date, calendars list: [EKCalendar]) -> [EKEvent] {
        guard !list.isEmpty else { return [] }
        var result: [EKEvent] = []
        var chunkStart = start
        while chunkStart < end {
            let chunkEnd = min(CalendarMath.calendar.date(byAdding: .year, value: 1, to: chunkStart) ?? end, end)
            let predicate = eventStore.predicateForEvents(withStart: chunkStart, end: chunkEnd, calendars: list)
            // An event crossing a chunk boundary comes back twice; keep the copy from the chunk it starts in.
            result += eventStore.events(matching: predicate).filter { $0.startDate >= chunkStart }
            chunkStart = chunkEnd
        }
        return result
    }

    /// The latest past event for each distinct title containing `query`, newest first.
    func history(matching query: String, limit: Int = 6) -> [EKEvent] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        if historyCache == nil {
            let now = Date.now
            let start = CalendarMath.calendar.date(byAdding: .year, value: -3, to: now) ?? now
            historyCache = fetch(from: start, to: CalendarMath.addDays(1, to: now), calendars: displayableCalendars)
                .sorted { $0.startDate > $1.startDate }
        }
        var seen = Set<String>()
        var result: [EKEvent] = []
        for event in historyCache ?? [] {
            guard let title = event.title, title.localizedStandardContains(text), seen.insert(title).inserted else { continue }
            result.append(event)
            if result.count == limit { break }
        }
        return result
    }

    /// Events whose title, location or notes contain `query`, two years either side of today.
    func search(_ query: String) -> [EKEvent] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        let now = Date.now
        let start = CalendarMath.calendar.date(byAdding: .year, value: -2, to: now) ?? now
        let end = CalendarMath.calendar.date(byAdding: .year, value: 2, to: now) ?? now
        return (fetch(from: start, to: end, calendars: visibleCalendars) + sharedEvents())
            .filter {
                ($0.title ?? "").localizedStandardContains(text)
                    || ($0.location ?? "").localizedStandardContains(text)
                    || ($0.notes ?? "").localizedStandardContains(text)
            }
            .sorted { $0.startDate < $1.startDate }
            .prefix(300)
            .map { $0 }
    }

    /// Saves to the pair's shared calendar or to Apple's, by 「相手と共有する」; switching moves the event across.
    func save(_ draft: EventDraft, to event: EKEvent? = nil, span: EKSpan = .thisEvent) throws {
        let share = draft.isShared && canShare
        if let event, let id = event.sharedID {
            if share {
                pair?.updateEvent(id, draft)
            } else {
                try saveToApple(draft, span: .thisEvent)
                pair?.deleteEvent(id, title: draft.title, day: draft.start)
            }
        } else if let event {
            if share {
                var plain = draft
                plain.recurrence = Recurrence()
                pair?.createEvent(plain)
                markOwnWrite()
                try eventStore.remove(event, span: span, commit: true)
                reload()
            } else {
                try saveToApple(draft, to: event, span: span)
            }
        } else if share {
            var plain = draft
            plain.recurrence = Recurrence()
            pair?.createEvent(plain)
        } else {
            try saveToApple(draft, span: span)
        }
    }

    private func saveToApple(_ draft: EventDraft, to event: EKEvent? = nil, span: EKSpan) throws {
        let target = event ?? EKEvent(eventStore: eventStore)
        var plain = draft
        plain.isShared = false
        plain.apply(to: target, calendar: calendar(id: draft.calendarID) ?? defaultCalendar)
        markOwnWrite()
        try eventStore.save(target, span: span, commit: true)
        reload()
    }

    /// `recordUndo: false` for deletes that are themselves an undo (removing duplicates), so no toast follows.
    func delete(_ event: EKEvent, span: EKSpan = .thisEvent, recordUndo: Bool = true) throws {
        var draft = EventDraft(event: event)
        // One occurrence comes back as a standalone event; "future events" comes back as a series from that day.
        if span == .thisEvent { draft.recurrence = Recurrence() }
        if let id = event.sharedID {
            pair?.deleteEvent(id, title: draft.title, day: draft.start)
        } else {
            markOwnWrite()
            try eventStore.remove(event, span: span, commit: true)
            reload()
        }
        if recordUndo { lastDeleted = DeletedEvent(draft: draft) }
    }

    func undoDelete() throws {
        guard let deleted = lastDeleted else { return }
        lastDeleted = nil
        try save(deleted.draft)
    }

    func clearLastDeleted(_ id: UUID) {
        if lastDeleted?.id == id { lastDeleted = nil }
    }

    /// Moves to `day`, keeping the time of day and length.
    func move(_ event: EKEvent, to day: Date, span: EKSpan = .thisEvent) throws {
        let offset = CalendarMath.days(from: event.startDate, to: day)
        guard offset != 0 else { return }
        let start = CalendarMath.addDays(offset, to: event.startDate)
        let end = CalendarMath.addDays(offset, to: event.endDate)
        event.startDate = start
        event.endDate = end
        if let id = event.sharedID {
            pair?.moveEvent(id, start: start, end: end, title: event.title ?? "")
            return
        }
        markOwnWrite()
        try eventStore.save(event, span: span, commit: true)
        reload()
    }

    /// One-off copies on each of `days`, keeping the time of day and length. Returns them for undo.
    @discardableResult
    func duplicate(_ event: EKEvent, to days: [Date]) throws -> [EKEvent] {
        var draft = EventDraft(event: event)
        draft.recurrence = Recurrence()
        var copies: [EKEvent] = []
        if event.isShared {
            for day in days {
                let placed = draft.placed(on: day)
                if let id = pair?.createEvent(placed) { copies.append(makeShared(id: id, draft: placed)) }
            }
            return copies
        }
        markOwnWrite()
        for day in days {
            let copy = EKEvent(eventStore: eventStore)
            draft.placed(on: day).apply(to: copy, calendar: event.calendar)
            try eventStore.save(copy, span: .thisEvent, commit: false)
            copies.append(copy)
        }
        try eventStore.commit()
        reload()
        return copies
    }
}
