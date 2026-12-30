import Foundation
import WidgetKit

/// Writes what the widget can't read by itself (settings, the pair's events, 会う日) and refreshes it.
@MainActor
enum WidgetBridge {
    static func publish(pair: PairStore) {
        let defaults = AppGroup.defaults
        var snapshot = WidgetSnapshot.load()
        snapshot.weekStart = defaults.object(forKey: SettingsKey.weekStart) as? Int ?? 1
        snapshot.hiddenCalendars = defaults.stringArray(forKey: SettingsKey.hiddenCalendars) ?? []
        snapshot.holidayCalendar = defaults.string(forKey: SettingsKey.holidayCalendar) ?? ""
        snapshot.background = defaults.string(forKey: SettingsKey.widgetBackground)
        // Still connecting: keep what the widget had rather than blanking it.
        if pair.isLoaded {
            let from = CalendarMath.addDays(-8, to: .now)
            let to = CalendarMath.addDays(60, to: .now)
            snapshot.sharedEvents = pair.isPaired
                ? pair.events.filter { $0.draft.end >= from && $0.draft.start < to }.map {
                    .init(id: $0.id, title: $0.draft.title, start: $0.draft.start, end: $0.draft.end, isAllDay: $0.draft.isAllDay)
                }
                : []
            snapshot.meetDays = pair.isPaired
                ? pair.meetVotes.keys.filter { pair.meetState($0) == .both }.sorted()
                : defaults.stringArray(forKey: SettingsKey.meetDays) ?? []
        }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
