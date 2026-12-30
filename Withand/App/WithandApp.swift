import BackgroundTasks
import FirebaseCore
import EventKit
import SwiftUI

@main
struct WithandApp: App {
    @State private var store = CalendarStore()
    @State private var templates = TemplateStore()
    @State private var toasts = ToastCenter()
    @State private var meetDays = MeetDayStore()
    @State private var pair = PairStore.shared
    @AppStorage(SettingsKey.theme, store: AppGroup.defaults) private var theme = AppTheme.system.rawValue

    init() {
        if PairStore.isConfigured { FirebaseApp.configure() }
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(templates)
                .environment(toasts)
                .environment(meetDays)
                .environment(pair)
                // Buttons are black / white; the checkmark, ＋ and 保存 set the brand color themselves.
                .tint(.primary)
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .preferredColorScheme(AppTheme(rawValue: theme)?.colorScheme)
                .task {
                    store.pair = pair
                    meetDays.pair = pair
                    await pair.start()
                }
        }
    }
}

/// Checks the pair's activity now and then while the app is closed, as far as iOS allows,
/// and turns the partner's news into local notifications.
enum BackgroundRefresh {
    static let identifier = "com.ffuime.withand.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            schedule()
            let work = Task { @MainActor in
                await PairStore.shared.refreshInBackground()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Asks for calendar access first; the calendar once it's granted.
private struct RootView: View {
    @Environment(CalendarStore.self) private var store
    @Environment(PairStore.self) private var pair
    @Environment(MeetDayStore.self) private var meetDays
    @AppStorage(SettingsKey.weekStart, store: AppGroup.defaults) private var weekStart = 1
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch store.access {
            case .granted:
                HomeView().task { Self.seed() }
            case .undetermined:
                Color(.systemBackground)
                    .task { await store.requestAccess() }
            case .denied:
                ContentUnavailableView {
                    Label("カレンダーへのアクセスが必要です", systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text("設定アプリで「カレンダー」へのフルアクセスを許可してください。")
                } actions: {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Text("設定を開く").foregroundStyle(Color(.systemBackground))
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        // Whatever the widget shows has changed: hand it over once things settle.
        .task(id: widgetInputs) {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { WidgetBridge.publish(pair: pair) }
        }
        .onChange(of: scenePhase) { _, phase in
            pair.isActive = phase == .active
            switch phase {
            case .active: store.refreshStatus()
            case .background:
                BackgroundRefresh.schedule()
                WidgetBridge.publish(pair: pair)
            default: break
            }
        }
    }

    private struct WidgetInputs: Equatable {
        let access: CalendarAccess
        let calendars: Int
        let events: Int
        let votes: [String: Set<String>]
        let hearts: Set<String>
        let weekStart: Int
        let paired: Bool
        let loaded: Bool
    }

    private var widgetInputs: WidgetInputs {
        WidgetInputs(
            access: store.access, calendars: store.revision, events: pair.eventsRevision, votes: pair.meetVotes,
            hearts: meetDays.days, weekStart: weekStart, paired: pair.isPaired, loaded: pair.isLoaded
        )
    }

    static func seed() {
        let store = EKEventStore()
        guard let source = store.sources.first(where: { $0.sourceType == .local }) ?? store.sources.first else { return }
        var made: [EKCalendar] = []
        for (n, c) in [("仕事", UIColor.systemBlue), ("家", UIColor.systemOrange), ("日本の祝日", UIColor.red)] {
            let cal = EKCalendar(for: .event, eventStore: store)
            cal.title = n; cal.cgColor = c.cgColor; cal.source = source
            try? store.saveCalendar(cal, commit: true)
            made.append(cal)
        }
        let today = Calendar.current.startOfDay(for: .now)
        for d in -4...4 {
            let day = Calendar.current.date(byAdding: .day, value: d, to: today)!
            for k in 0..<(abs(d) + 1) {
                let e = EKEvent(eventStore: store)
                e.title = "予定\(k) ミーティング"; e.calendar = made[k % 2]
                e.isAllDay = k == 1
                e.startDate = day.addingTimeInterval(Double(9 + k) * 3600); e.endDate = e.startDate.addingTimeInterval(k == 2 ? 100_000 : 3600)
                try? store.save(e, span: .thisEvent, commit: true)
            }
        }
        let h = EKEvent(eventStore: store)
        h.title = "元日"; h.calendar = made[2]; h.isAllDay = true
        h.startDate = Calendar.current.date(byAdding: .day, value: 1, to: today)!; h.endDate = h.startDate
        try? store.save(h, span: .thisEvent, commit: true)
    }
}
