import SwiftUI
import UIKit

/// Which app opens an event's 場所 (chosen in 設定).
enum MapApp: String, CaseIterable, Identifiable {
    case apple, google

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: "Apple マップ"
        case .google: "Google マップ"
        }
    }
}

enum ExternalLinks {
    /// What was typed in the URL field as a link: "example.com" becomes https://example.com.
    static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty, url.host != nil || scheme != "http" && scheme != "https" {
            return url
        }
        guard trimmed.contains("."), let url = URL(string: "https://" + trimmed), url.host != nil else { return nil }
        return url
    }

    static func looksLikeURL(_ text: String) -> Bool { webURL(text) != nil }

    /// Opens a 場所 in the map app picked in settings. Google Maps falls back to its website when the app isn't installed.
    @MainActor
    static func openMap(_ location: String) {
        let query = location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? location
        let app = MapApp(rawValue: AppGroup.defaults.string(forKey: SettingsKey.mapApp) ?? "") ?? .apple
        let candidates: [String]
        switch app {
        case .apple:
            candidates = ["maps://?q=\(query)", "https://maps.apple.com/?q=\(query)"]
        case .google:
            candidates = ["comgooglemaps://?q=\(query)", "https://www.google.com/maps/search/?api=1&query=\(query)"]
        }
        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            if url.scheme == "https" || UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
    }
}
