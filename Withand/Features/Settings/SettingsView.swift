import EventKit
import SwiftUI

/// The calendar's settings: look, week start and which calendars are used.
struct SettingsView: View {
    @Environment(CalendarStore.self) private var store
    @AppStorage(SettingsKey.theme, store: AppGroup.defaults) private var theme = AppTheme.system.rawValue
    @AppStorage(SettingsKey.weekStart, store: AppGroup.defaults) private var weekStart = 1
    @AppStorage(SettingsKey.dimPastEvents) private var dimPast = false
    @AppStorage(SettingsKey.mapApp, store: AppGroup.defaults) private var mapApp = MapApp.apple.rawValue

    var body: some View {
        @Bindable var store = store
        Form {
            PairSettingsSection()

            Section("表示") {
                Picker("テーマ", selection: $theme) {
                    ForEach(AppTheme.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("週の始まり", selection: $weekStart) {
                    Text("日曜日").tag(1)
                    Text("月曜日").tag(2)
                }
                Toggle("過去の予定を薄く表示", isOn: $dimPast)
                    .tint(.brand)
            }

            Section("ウィジェット") {
                NavigationLink("透明な背景") { WidgetBackgroundView() }
            }

            Section {
                Picker("場所を開くアプリ", selection: $mapApp) {
                    ForEach(MapApp.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } footer: {
                Text("予定の「場所」をタップしたときに開くマップアプリです。")
            }

            Section {
                Picker("新規予定のカレンダー", selection: $store.defaultCalendarID) {
                    Text("システムの設定").tag("")
                    ForEach(store.writableCalendars, id: \.calendarIdentifier) { calendar in
                        Text(calendar.title).tag(calendar.calendarIdentifier)
                    }
                }
                Picker("祝日カレンダー", selection: $store.holidayCalendarID) {
                    Text("自動").tag("")
                    ForEach(store.calendars, id: \.calendarIdentifier) { calendar in
                        Text(calendar.title).tag(calendar.calendarIdentifier)
                    }
                }
            }

            ForEach(store.grouped(store.displayableCalendars)) { group in
                Section(group.source) {
                    ForEach(group.calendars, id: \.calendarIdentifier) { calendar in
                        Toggle(isOn: visibility(calendar)) {
                            HStack(spacing: 10) {
                                CalendarDot(color: Color(cgColor: calendar.cgColor))
                                Text(calendar.title)
                            }
                        }
                        .tint(.brand)
                    }
                }
            }

            Section {
                LabeledContent("バージョン", value: Self.version)
                LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "-")
            }
        }
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 1.0.0 (12): the number is the GitHub Actions run, so each build can be told apart.
    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(short) (\(build))"
    }

    private func visibility(_ calendar: EKCalendar) -> Binding<Bool> {
        Binding(
            get: { !store.hiddenCalendarIDs.contains(calendar.calendarIdentifier) },
            set: { shown in
                if shown {
                    store.hiddenCalendarIDs.remove(calendar.calendarIdentifier)
                } else {
                    store.hiddenCalendarIDs.insert(calendar.calendarIdentifier)
                }
            }
        )
    }
}
