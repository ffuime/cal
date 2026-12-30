import Foundation
import Security

/// The app's own settings, and the App Group folder when the install has one.
enum AppGroup {
    nonisolated(unsafe) static let defaults: UserDefaults = .standard

    static func migrate() {}

    /// The groups this install was signed with.
    /// Sideloading tools rename the group when they re-sign, so the real name is read from the installed profile.
    static let names: [String] = profileEntitlement("com.apple.security.application-groups")

    static let container: URL? = {
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        // Some tools name it after the app's own bundle ID, which the widget's ends one part later.
        let id = Bundle.main.bundleIdentifier ?? ""
        let guesses = ["group.\(id)", "group.\(id.split(separator: ".").dropLast().joined(separator: "."))", "group.com.ffuime.withand"]
        for group in (names + renamed).sorted() + guesses {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        }
        return nil
    }()

    /// A list from the Entitlements in embedded.mobileprovision (a signed envelope around a plain-text plist).
    private static func profileEntitlement(_ key: String) -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements[key] as? [String] ?? []
    }
}

/// Small named files the app hands to the widget. They go through the App Group and through the keychain:
/// an app and its widget re-signed with a free Apple ID get the same keychain group ("TEAMID.*") even when
/// the App Group is missing. Reading takes whichever has it.
enum SharedStore {
    private static let service = "com.ffuime.withand.shared"
    private static let probe = "probe"
    /// Left by the widget, so the app can tell that both see the same keychain.
    private static let widgetMark = "widget"

    static func read(_ name: String) -> Data? {
        if let folder = AppGroup.container, let data = try? Data(contentsOf: folder.appending(path: name)) { return data }
        return keychainRead(name)
    }

    @discardableResult
    static func write(_ name: String, _ data: Data) -> Bool {
        var saved = false
        if let folder = AppGroup.container {
            saved = (try? data.write(to: folder.appending(path: name), options: .atomic)) != nil
        }
        return keychainWrite(name, data) || saved
    }

    static func remove(_ name: String) {
        if let folder = AppGroup.container { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        SecItemDelete(query(name) as CFDictionary)
    }

    static func markWidget() {
        if keychainRead(widgetMark) == nil { keychainWrite(widgetMark, Data([1])) }
    }

    /// Whether what the app writes reaches the widget.
    static var reachesWidget: Bool {
        AppGroup.container != nil || keychainGroup?.hasSuffix(".*") == true || keychainRead(widgetMark) != nil
    }

    /// Where this process's keychain items land.
    static var keychainGroup: String? {
        keychainWrite(probe, Data([1]))
        var request = query(probe)
        request[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }

    private static func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
        ]
    }

    private static func keychainRead(_ name: String) -> Data? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    private static func keychainWrite(_ name: String, _ data: Data) -> Bool {
        // Readable while the phone is locked, so the widget can refresh then too.
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(name) as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query(name).merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
