import Foundation
import Observation

/// An event kept for reuse: dropped on a day from the template tray.
struct EventTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var draft: EventDraft
}

/// The tray's templates, in the user's order, saved in the App Group.
@MainActor
@Observable
final class TemplateStore {
    private(set) var templates: [EventTemplate]

    init() {
        if let data = AppGroup.defaults.data(forKey: SettingsKey.templates),
           let saved = try? JSONDecoder().decode([EventTemplate].self, from: data) {
            templates = saved
        } else {
            templates = []
        }
    }

    func template(id: UUID) -> EventTemplate? {
        templates.first { $0.id == id }
    }

    func upsert(_ template: EventTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        save()
    }

    func delete(id: UUID) {
        templates.removeAll { $0.id == id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        templates.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(templates) {
            AppGroup.defaults.set(data, forKey: SettingsKey.templates)
        }
    }
}

/// A template travels in a drag as plain text.
enum TemplateTransfer {
    private static let prefix = "withdays-template:"

    static func payload(_ id: UUID) -> String {
        prefix + id.uuidString
    }

    static func id(from text: String) -> UUID? {
        guard text.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(text.dropFirst(prefix.count)))
    }
}
