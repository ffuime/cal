import EventKit
import Foundation

/// An event's editable fields, detached from EventKit so it can be edited, undone and kept as a template.
struct EventDraft: Codable, Equatable {
    var title = ""
    var calendarID: String?
    var isAllDay = false
    var start: Date
    var end: Date
    var location = ""
    var url = ""
    var notes = ""
    var recurrence = Recurrence()
    /// 「相手と共有する」: kept in the pair's Firestore calendar instead of Apple's. On by default for new events.
    var isShared = true

    private enum CodingKeys: String, CodingKey {
        case title, calendarID, isAllDay, start, end, location, url, notes, recurrence, isShared
    }

    /// Older saved templates have no `isShared`; every field falls back to its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        calendarID = try c.decodeIfPresent(String.self, forKey: .calendarID)
        isAllDay = try c.decodeIfPresent(Bool.self, forKey: .isAllDay) ?? false
        start = try c.decodeIfPresent(Date.self, forKey: .start) ?? .now
        end = try c.decodeIfPresent(Date.self, forKey: .end) ?? start.addingTimeInterval(3600)
        location = try c.decodeIfPresent(String.self, forKey: .location) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        recurrence = try c.decodeIfPresent(Recurrence.self, forKey: .recurrence) ?? Recurrence()
        isShared = try c.decodeIfPresent(Bool.self, forKey: .isShared) ?? false
    }

    /// A new one-hour event on `day`: the next full hour when it is today, otherwise 9:00.
    init(day: Date) {
        let calendar = CalendarMath.calendar
        let base = CalendarMath.startOfDay(day)
        let hour: Int
        if CalendarMath.isSameDay(day, .now) {
            hour = min(23, calendar.component(.hour, from: .now) + 1)
        } else {
            hour = 9
        }
        start = calendar.date(byAdding: .hour, value: hour, to: base) ?? base
        end = start.addingTimeInterval(3600)
    }

    init(event: EKEvent) {
        title = event.title ?? ""
        calendarID = event.calendar?.calendarIdentifier
        isAllDay = event.isAllDay
        start = event.startDate
        end = event.endDate
        location = event.location ?? ""
        url = event.url?.absoluteString ?? ""
        notes = event.notes ?? ""
        recurrence = Recurrence(rule: event.recurrenceRules?.first)
        isShared = event.isShared
    }

    /// The same time of day and length, moved to `day`.
    func placed(on day: Date) -> EventDraft {
        var copy = self
        let offset = CalendarMath.days(from: start, to: day)
        copy.start = CalendarMath.addDays(offset, to: start)
        copy.end = CalendarMath.addDays(offset, to: end)
        return copy
    }

    func apply(to event: EKEvent, calendar: EKCalendar?) {
        event.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let calendar { event.calendar = calendar }
        event.isAllDay = isAllDay
        if isAllDay {
            // EventKit stores all-day events as whole days.
            let first = CalendarMath.startOfDay(start)
            let last = CalendarMath.startOfDay(max(start, end))
            event.startDate = first
            event.endDate = CalendarMath.addDays(1, to: last).addingTimeInterval(-1)
        } else {
            event.startDate = start
            event.endDate = max(start, end)
        }
        event.location = location.isEmpty ? nil : location
        event.url = url.isEmpty ? nil : URL(string: url)
        event.notes = notes.isEmpty ? nil : notes
        if let rules = event.recurrenceRules {
            for rule in rules { event.removeRecurrenceRule(rule) }
        }
        if let rule = recurrence.rule() { event.addRecurrenceRule(rule) }
    }
}

enum RepeatFrequency: String, Codable, CaseIterable {
    case none, daily, weekly, monthly, yearly

    var label: String {
        switch self {
        case .none: "なし"
        case .daily: "毎日"
        case .weekly: "毎週"
        case .monthly: "毎月"
        case .yearly: "毎年"
        }
    }
}

/// A weekday for 「第2火曜日」-style rules; 1 = Sunday … 7 = Saturday.
struct OrdinalDay: Codable, Hashable {
    let weekday: Int

    static let all = (1...7).map(OrdinalDay.init(weekday:))

    var label: String { "\(CalendarMath.weekdaySymbols[weekday - 1])曜日" }
}

struct Recurrence: Codable, Equatable {
    enum MonthlyMode: String, Codable {
        /// The same day of the month as the start.
        case sameDay
        /// The chosen days of the month.
        case days
        /// 「第N◯曜日」
        case ordinal
    }

    var frequency: RepeatFrequency = .none
    /// Weekly: 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = []
    var monthlyMode: MonthlyMode = .sameDay
    var monthDays: Set<Int> = []
    var ordinal = 1
    var ordinalDay = OrdinalDay(weekday: 2)

    /// 1–4 and -1 (最終).
    static let ordinals = [1, 2, 3, 4, -1]

    static func ordinalLabel(_ ordinal: Int) -> String {
        ordinal == -1 ? "最終" : "第\(ordinal)"
    }

    init() {}

    init(rule: EKRecurrenceRule?) {
        guard let rule else { return }
        switch rule.frequency {
        case .daily: frequency = .daily
        case .weekly:
            frequency = .weekly
            weekdays = Set((rule.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue })
        case .monthly:
            frequency = .monthly
            if let days = rule.daysOfTheMonth, !days.isEmpty {
                monthlyMode = .days
                monthDays = Set(days.map(\.intValue).filter { $0 > 0 })
            } else if let day = rule.daysOfTheWeek?.first, day.weekNumber != 0 {
                monthlyMode = .ordinal
                ordinal = day.weekNumber
                ordinalDay = OrdinalDay(weekday: day.dayOfTheWeek.rawValue)
            }
        case .yearly: frequency = .yearly
        @unknown default: break
        }
    }

    var monthlySummary: String? {
        switch monthlyMode {
        case .sameDay: nil
        case .days: monthDays.sorted().map { "\($0)日" }.joined(separator: "・")
        case .ordinal: "\(Self.ordinalLabel(ordinal))\(ordinalDay.label)"
        }
    }

    var summary: String {
        switch frequency {
        case .weekly:
            let names = CalendarMath.orderedWeekdays(weekStart: 1)
                .filter(weekdays.contains)
                .map { CalendarMath.weekdaySymbols[$0 - 1] }
            return names.isEmpty ? frequency.label : "毎週 \(names.joined(separator: "・"))"
        case .monthly:
            if let detail = monthlySummary { return "毎月 \(detail)" }
            return frequency.label
        default:
            return frequency.label
        }
    }

    func rule() -> EKRecurrenceRule? {
        switch frequency {
        case .none:
            return nil
        case .daily:
            return EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        case .weekly:
            let days = weekdays.sorted().compactMap { EKWeekday(rawValue: $0) }.map { EKRecurrenceDayOfWeek($0) }
            return EKRecurrenceRule(
                recurrenceWith: .weekly, interval: 1,
                daysOfTheWeek: days.isEmpty ? nil : days,
                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                setPositions: nil, end: nil
            )
        case .monthly:
            switch monthlyMode {
            case .sameDay:
                return EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
            case .days:
                return EKRecurrenceRule(
                    recurrenceWith: .monthly, interval: 1,
                    daysOfTheWeek: nil,
                    daysOfTheMonth: monthDays.sorted().map { NSNumber(value: $0) },
                    monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                    setPositions: nil, end: nil
                )
            case .ordinal:
                guard let weekday = EKWeekday(rawValue: ordinalDay.weekday) else { return nil }
                return EKRecurrenceRule(
                    recurrenceWith: .monthly, interval: 1,
                    daysOfTheWeek: [EKRecurrenceDayOfWeek(weekday, weekNumber: ordinal)],
                    daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                    setPositions: nil, end: nil
                )
            }
        case .yearly:
            return EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        }
    }
}
