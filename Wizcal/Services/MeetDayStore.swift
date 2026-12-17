import Foundation
import Observation
import WidgetKit

/// Days marked 「会う日」 with the heart in a day cell. Kept as yyyy-MM-dd strings in the App Group.
@MainActor
@Observable
final class MeetDayStore {
    private(set) var days: Set<String>

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = CalendarMath.calendar
        formatter.timeZone = CalendarMath.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init() {
        days = Set(AppGroup.defaults.stringArray(forKey: SettingsKey.meetDays) ?? [])
    }

    private static func key(_ day: Date) -> String {
        formatter.string(from: day)
    }

    func contains(_ day: Date) -> Bool {
        days.contains(Self.key(day))
    }

    func toggle(_ day: Date) {
        let key = Self.key(day)
        if days.contains(key) { days.remove(key) } else { days.insert(key) }
        AppGroup.defaults.set(days.sorted(), forKey: SettingsKey.meetDays)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
