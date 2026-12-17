import Foundation
import Observation

/// Days marked 「会う日」 with the heart in a day cell.
/// Alone, a heart is just on or off and stays on this device; once paired, each of the two has their own
/// heart on a day and it is 会う日 when both are on (kept in Firestore by PairStore).
@MainActor
@Observable
final class MeetDayStore {
    private(set) var days: Set<String>
    @ObservationIgnored var pair: PairStore?

    init() {
        days = Set(AppGroup.defaults.stringArray(forKey: SettingsKey.meetDays) ?? [])
    }

    private static func key(_ day: Date) -> String {
        PairStore.dayFormatter.string(from: day)
    }

    /// The hearts made before pairing, handed over when joining a pair.
    var localKeys: [String] { days.sorted() }

    func state(_ day: Date) -> MeetState {
        let key = Self.key(day)
        if let pair, pair.isPaired { return pair.meetState(key) }
        return days.contains(key) ? .both : .none
    }

    func toggle(_ day: Date) {
        let key = Self.key(day)
        if let pair, pair.isPaired {
            pair.toggleMeet(key)
            return
        }
        if days.contains(key) { days.remove(key) } else { days.insert(key) }
        AppGroup.defaults.set(days.sorted(), forKey: SettingsKey.meetDays)
    }
}
