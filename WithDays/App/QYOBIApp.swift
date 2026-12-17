import SwiftUI
import WidgetKit

@main
struct QYOBIApp: App {
    @State private var store = CalendarStore()
    @State private var templates = TemplateStore()
    @State private var toasts = ToastCenter()
    @State private var meetDays = MeetDayStore()
    @AppStorage(SettingsKey.theme, store: AppGroup.defaults) private var theme = AppTheme.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(templates)
                .environment(toasts)
                .environment(meetDays)
                .tint(.brand)
                .preferredColorScheme(AppTheme(rawValue: theme)?.colorScheme)
                .onChange(of: theme) { _, _ in WidgetCenter.shared.reloadAllTimelines() }
        }
    }
}

/// Asks for calendar access first; the calendar once it's granted.
private struct RootView: View {
    @Environment(CalendarStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch store.access {
            case .granted:
                HomeView()
            case .undetermined:
                Color(.systemBackground)
                    .task { await store.requestAccess() }
            case .denied:
                ContentUnavailableView {
                    Label("カレンダーへのアクセスが必要です", systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text("設定アプリで「カレンダー」へのフルアクセスを許可してください。")
                } actions: {
                    Button("設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshStatus() }
        }
    }
}
