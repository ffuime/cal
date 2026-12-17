import Foundation

/// Settings shared with the widget. Falls back to the app's own defaults when the group isn't available
/// (e.g. an unsigned build without the App Group entitlement).
enum AppGroup {
    static let id = "group.com.ffuime.wizcal"

    nonisolated(unsafe) static let defaults: UserDefaults = UserDefaults(suiteName: id) ?? .standard

    private static let migratedKey = "appGroupMigrated"

    /// Copies settings saved before the App Group existed, once.
    static func migrate() {
        guard defaults !== UserDefaults.standard, !defaults.bool(forKey: migratedKey) else { return }
        let keys = [
            SettingsKey.theme, SettingsKey.weekStart, SettingsKey.hiddenCalendars,
            SettingsKey.holidayCalendar, SettingsKey.defaultCalendar, SettingsKey.templates,
        ]
        for key in keys {
            if defaults.object(forKey: key) == nil, let value = UserDefaults.standard.object(forKey: key) {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: migratedKey)
    }
}
