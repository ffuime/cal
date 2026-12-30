import Foundation

/// The app's own settings, and the folder it shares with the widget.
enum AppGroup {
    nonisolated(unsafe) static let defaults: UserDefaults = .standard

    static func migrate() {}

    /// The shared folder, or nil when the app was installed without an App Group.
    /// Sideloading tools rename the group when they re-sign, so the real name is read from the installed profile.
    static let container: URL? = {
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        for group in (profileGroups() + renamed).sorted() + ["group.com.ffuime.withand"] {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        }
        return nil
    }()

    /// The groups in embedded.mobileprovision (a signed envelope around a plain-text plist).
    private static func profileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
