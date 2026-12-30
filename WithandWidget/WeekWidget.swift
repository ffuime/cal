import AppIntents
import EventKit
import SwiftUI
import WidgetKit

@main
struct WithandWidgetBundle: WidgetBundle {
    var body: some Widget {
        SimpleWeekWidget()
        WeekWidget()
    }
}

/// The background comes from the app's settings. Needs nothing from App Intents, which not every sideloaded install can run.
struct SimpleWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SimpleWeekWidget", provider: SimpleWeekProvider()) { entry in
            WeekWidgetView(entry: entry)
        }
        .configurationDisplayName("今週の予定")
        .description("1週間の予定を表示します。背景はアプリの設定で変えられます。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

/// Each widget has its own background setting.
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WeekWidget", intent: WeekWidgetIntent.self, provider: WeekProvider()) { entry in
            WeekWidgetView(entry: entry)
        }
        .configurationDisplayName("今週の予定（個別設定）")
        .description("背景をウィジェットごとに変えられます。日付をタップするとその日を開きます。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: Settings (long press → ウィジェットを編集)

enum WidgetBackground: String, AppEnum {
    case light, dark, transparent

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "背景" }
    static var caseDisplayRepresentations: [WidgetBackground: DisplayRepresentation] {
        [.light: "ライト", .dark: "ダーク", .transparent: "透明"]
    }
}

struct WeekWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "今週の予定" }
    static var description: IntentDescription { "1週間の予定を表示します。" }

    @Parameter(title: "背景", default: .light)
    var background: WidgetBackground
}

// MARK: Data

struct WeekEntry: TimelineEntry {
    let date: Date
    let days: [WeekDay]
    let hasAccess: Bool
    var background: WidgetBackground = .light
    /// The wallpaper behind the widget, once registered in the app.
    var wallpaper: UIImage?
}

struct WeekDay: Identifiable {
    let date: Date
    var isHoliday = false
    var isMeetDay = false
    var events: [WeekEvent] = []

    var id: Date { date }
}

struct WeekEvent: Identifiable {
    let id: String
    let title: String
    let color: Color
    let start: Date
    let end: Date
    let isAllDay: Bool

    func overlaps(_ day: Date) -> Bool {
        if isAllDay { return CalendarMath.startOfDay(start) <= day && day <= CalendarMath.startOfDay(end) }
        return start < CalendarMath.addDays(1, to: day) && max(start, end.addingTimeInterval(-1)) >= day
    }

    /// The time shown on `day`; nothing when it runs through the whole day.
    func time(on day: Date) -> String? {
        if isAllDay { return nil }
        if start >= day { return Fmt.time(start) }
        return end < CalendarMath.addDays(1, to: day) ? "～" + Fmt.time(end) : nil
    }
}

struct SimpleWeekProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekEntry { WeekLoader.placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        completion(WeekLoader.entries(at: [.now], nil, context.family)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        completion(WeekLoader.timeline(nil, context.family))
    }
}

struct WeekProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WeekEntry { WeekLoader.placeholder }

    func snapshot(for configuration: WeekWidgetIntent, in context: Context) async -> WeekEntry {
        WeekLoader.entries(at: [.now], configuration.background, context.family)[0]
    }

    func timeline(for configuration: WeekWidgetIntent, in context: Context) async -> Timeline<WeekEntry> {
        WeekLoader.timeline(configuration.background, context.family)
    }
}

enum WeekLoader {
    static var placeholder: WeekEntry {
        WeekEntry(date: .now, days: weekDays(from: .now, weekStart: 1).map { WeekDay(date: $0) }, hasAccess: true)
    }

    /// The app reloads the widget itself; this catches edits made in other apps, and the change of day.
    static func timeline(_ background: WidgetBackground?, _ family: WidgetFamily) -> Timeline<WeekEntry> {
        let midnight = CalendarMath.addDays(1, to: CalendarMath.startOfDay(.now))
        return Timeline(entries: entries(at: [.now, midnight], background, family), policy: .after(Date(timeIntervalSinceNow: 60 * 60)))
    }

    /// `background` nil means the one chosen in the app.
    static func entries(at dates: [Date], _ background: WidgetBackground?, _ family: WidgetFamily) -> [WeekEntry] {
        WidgetLog.start(background == nil ? "今週の予定" : "個別設定")
        SharedStore.markWidget()
        let snapshot = WidgetSnapshot.load()
        let background = background ?? snapshot.background.flatMap(WidgetBackground.init) ?? .light
        let wallpaper = background == .transparent ? TransparentBackground.image(family == .systemLarge ? .large : .medium) : nil
        WidgetLog.mark("設定を読み込み")
        let store = EKEventStore.authorizationStatus(for: .event) == .fullAccess ? EKEventStore() : nil
        let calendars = store?.calendars(for: .event) ?? []
        WidgetLog.mark(store == nil ? "カレンダーの許可なし" : "カレンダー\(calendars.count)個")
        let entries = dates.map { date in
            var entry = load(at: date, snapshot, store, calendars)
            entry.background = background
            entry.wallpaper = wallpaper
            return entry
        }
        WidgetLog.mark("完了・予定\(entries[0].days.reduce(0) { $0 + $1.events.count })件")
        return entries
    }

    /// The week containing `date`, starting on the app's week-start setting.
    static func weekDays(from date: Date, weekStart: Int) -> [Date] {
        let today = CalendarMath.startOfDay(date)
        let start = CalendarMath.addDays(-((CalendarMath.weekday(today) - weekStart + 7) % 7), to: today)
        return (0..<7).map { CalendarMath.addDays($0, to: start) }
    }

    private static func load(at date: Date, _ snapshot: WidgetSnapshot, _ store: EKEventStore?, _ calendars: [EKCalendar]) -> WeekEntry {
        let days = weekDays(from: date, weekStart: snapshot.weekStart)
        let end = CalendarMath.addDays(7, to: days[0])
        let meetDays = Set(snapshot.meetDays)

        var events = snapshot.sharedEvents.map {
            WeekEvent(id: $0.id, title: $0.title, color: .brand, start: $0.start, end: $0.end, isAllDay: $0.isAllDay)
        }
        var holidays = Set<Date>()
        if let store {
            // Same holiday and visibility settings as the app: holidays only color dates.
            let holidayCalendar = calendars.first { $0.calendarIdentifier == snapshot.holidayCalendar }
                ?? calendars.first { $0.title.contains("祝日") }
                ?? calendars.first { $0.type == .subscription && $0.title.localizedCaseInsensitiveContains("holiday") }
            let visible = calendars.filter {
                $0.calendarIdentifier != holidayCalendar?.calendarIdentifier && !snapshot.hiddenCalendars.contains($0.calendarIdentifier)
            }
            if !visible.isEmpty {
                events += store.events(matching: store.predicateForEvents(withStart: days[0], end: end, calendars: visible)).map(event)
            }
            if let holidayCalendar {
                let found = store.events(matching: store.predicateForEvents(withStart: days[0], end: end, calendars: [holidayCalendar])).map(event)
                holidays = Set(days.filter { day in found.contains { $0.overlaps(day) } })
            }
        }

        let week = days.map { day in
            WeekDay(
                date: day,
                isHoliday: holidays.contains(day),
                isMeetDay: meetDays.contains(DeepLink.key(for: day)),
                events: events.filter { $0.overlaps(day) }.sorted { a, b in
                    if a.isAllDay != b.isAllDay { return a.isAllDay }
                    return a.start < b.start
                }
            )
        }
        return WeekEntry(date: date, days: week, hasAccess: store != nil)
    }

    private static func event(_ event: EKEvent) -> WeekEvent {
        WeekEvent(
            id: "\(event.eventIdentifier ?? "")-\(event.startDate.timeIntervalSince1970)",
            title: event.title ?? "",
            color: event.calendar.map { Color(cgColor: $0.cgColor) } ?? .gray,
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay
        )
    }
}

// MARK: Views

struct WeekWidgetView: View {
    let entry: WeekEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// 透明 was picked but no wallpaper is registered yet. (The clear and tinted Home Screens need none.)
    private var needsWallpaper: Bool {
        entry.background == .transparent && entry.wallpaper == nil && renderingMode == .fullColor
    }

    private var scheme: ColorScheme {
        switch entry.background {
        case .light: .light
        case .dark: .dark
        case .transparent: entry.wallpaper.map(TransparentBackground.isDark) == false ? .light : .dark
        }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, scheme)
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder
    private var content: some View {
        if needsWallpaper {
            Text("アプリの 設定 →「ウィジェット」で\n透明な背景を登録してください")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !entry.hasAccess {
            Text("Withand. を開いて、カレンダーへのアクセスを許可してください。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if family == .systemLarge {
            WeekRows(entry: entry)
        } else {
            WeekColumns(entry: entry)
        }
    }

    @ViewBuilder
    private var background: some View {
        switch entry.background {
        case .light: Color.white
        case .dark: Color(white: 0.11)
        case .transparent:
            if let wallpaper = entry.wallpaper {
                Image(uiImage: wallpaper).resizable()
            } else {
                Color(uiColor: TransparentBackground.marker)
            }
        }
    }
}

/// Medium: seven columns like a row of the app's month grid.
private struct WeekColumns: View {
    let entry: WeekEntry
    private static let maxRows = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.monthTitle(entry.date))
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
            HStack(alignment: .top, spacing: 0) {
                ForEach(entry.days) { day in
                    Link(destination: DeepLink.url(for: day.date)) { column(day) }
                }
            }
        }
    }

    private func column(_ day: WeekDay) -> some View {
        let shown = day.events.count > Self.maxRows ? Self.maxRows - 1 : day.events.count
        return VStack(alignment: .leading, spacing: 2) {
            WeekdayLabel(day: day)
                .frame(maxWidth: .infinity)
            DayNumber(day: day, now: entry.date)
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(Color.dayLine)
                .frame(height: 1)
            ForEach(day.events.prefix(shown)) { WidgetChip(event: $0) }
            if day.events.count > shown {
                Text("+\(day.events.count - shown)")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
    }
}

/// Large: a row per day, with times.
private struct WeekRows: View {
    let entry: WeekEntry
    private static let maxLines = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Fmt.monthTitle(entry.date))
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .padding(.bottom, 4)
            ForEach(entry.days) { day in
                Link(destination: DeepLink.url(for: day.date)) { row(day) }
            }
        }
    }

    private func row(_ day: WeekDay) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(spacing: 0) {
                WeekdayLabel(day: day)
                DayNumber(day: day, now: entry.date)
            }
            .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(day.events.prefix(Self.maxLines)) { line($0, on: day.date) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if day.events.count > Self.maxLines {
                Text("+\(day.events.count - Self.maxLines)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.dayLine)
                .frame(height: 0.5)
        }
        .clipped()
        .contentShape(Rectangle())
    }

    private func line(_ event: WeekEvent, on day: Date) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(event.color)
                .frame(width: 3, height: 12)
            Text(event.time(on: day) ?? "終日")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
            Text(event.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

private struct WeekdayLabel: View {
    let day: WeekDay

    var body: some View {
        let weekday = CalendarMath.weekday(day.date)
        Text(CalendarMath.weekdaySymbols[weekday - 1])
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(Color.dayNumber(weekday: weekday, isHoliday: day.isHoliday))
    }
}

/// The date, on a brand circle today, with a heart on 会う日.
private struct DayNumber: View {
    let day: WeekDay
    let now: Date

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isToday = CalendarMath.isSameDay(day.date, now)
        Text("\(CalendarMath.day(day.date))")
            .font(.system(size: 12, weight: isToday ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(isToday ? Color.white : Color.dayNumber(weekday: CalendarMath.weekday(day.date), isHoliday: day.isHoliday))
            .frame(width: 18, height: 18)
            .background {
                // Clear and tinted Home Screens flatten colors to one, so fills go faint to keep the text readable.
                if isToday { Circle().fill(Color.brand.opacity(renderingMode == .fullColor ? 1 : 0.3)) }
            }
            .overlay(alignment: .topTrailing) {
                if day.isMeetDay {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Color.meet)
                        .offset(x: 8, y: -1)
                }
            }
    }
}

/// Like the app's grid: no wrapping or ellipsis, the text is just cut off at the column edge.
private struct WidgetChip: View {
    let event: WeekEvent

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        // The clear base takes the column width; the overlaid text can be wider and gets clipped.
        Color.clear
            .frame(height: 13)
            .overlay(alignment: .leading) {
                Text(event.title)
                    .font(.system(size: 9, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(event.isAllDay ? Color.white : event.color)
                    .padding(.horizontal, event.isAllDay ? 4 : 0)
            }
            .background {
                if event.isAllDay { Capsule().fill(event.color.opacity(renderingMode == .fullColor ? 1 : 0.3)) }
            }
            .clipShape(event.isAllDay ? AnyShape(Capsule()) : AnyShape(Rectangle()))
    }
}
