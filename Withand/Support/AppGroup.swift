import Foundation

/// Where the app keeps its settings. (There is no widget for now, so nothing is shared through an App Group.)
enum AppGroup {
    nonisolated(unsafe) static let defaults: UserDefaults = .standard

    static func migrate() {}
}
