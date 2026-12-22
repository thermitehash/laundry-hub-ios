import Foundation

/// What a day is, for suggestions (server `schedule.py` DAY_TYPES).
public enum DayType: String, CaseIterable, Sendable, Identifiable {
    case work, off, uniform, away
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

/// Where a person's days come from (`source`).
public enum DaySource: String, CaseIterable, Sendable, Identifiable {
    case schedule, calendar, inferred
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .schedule: "A weekly plan or rotation"
        case .calendar: "A calendar"
        case .inferred: "What I usually wear"
        }
    }
}

/// A Home Assistant calendar to pick from.
public struct CalendarChoice: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// `calendar.work_shifts` → "Work shifts".
    public static func fallbackName(_ id: String) -> String {
        let text = id.split(separator: ".").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? id
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The calendars in HA's `config/entity_registry/list_for_display` answer (`ei` is the id, `en` the name).
    public static func fromRegistry(_ json: JSONValue) -> [CalendarChoice] {
        (json["entities"]?.arrayValue ?? []).compactMap { entity in
            guard let id = entity["ei"]?.stringValue, id.hasPrefix("calendar.") else { return nil }
            let name = entity["en"]?.stringValue ?? ""
            return CalendarChoice(id: id, name: name.isEmpty ? fallbackName(id) : name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

public extension DaySchedule {
    static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    /// The server takes 1 to 28 days in a rotation.
    static let maxRotation = 28

    var daySource: DaySource { source.flatMap(DaySource.init) ?? .schedule }

    /// The day type the weekly plan gives a weekday; the server's own default is Monday to Friday at work.
    func planned(_ weekday: String) -> String {
        week[weekday] ?? (["sat", "sun"].contains(weekday) ? "off" : "work")
    }

    /// Only what changed, as `owner/settings {schedule}` merges it: the changed weekdays, the rotation as a whole,
    /// and the changed single days (null puts a day back). Edits made elsewhere to anything else stay.
    func changes(from old: DaySchedule) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if daySource != old.daySource { out["source"] = .string(daySource.rawValue) }
        if calendar != old.calendar { out["calendar"] = JSONValue(calendar) }
        let days = Self.weekdays.filter { planned($0) != old.planned($0) }
        if !days.isEmpty { out["week"] = .object(Dictionary(uniqueKeysWithValues: days.map { ($0, .string(planned($0))) })) }
        if rotation != old.rotation {
            out["rotation"] = rotation.map { .object(["anchor": .string($0.anchor), "pattern": JSONValue($0.pattern)]) } ?? .null
        }
        if let shiftStart, shiftStart != old.shiftStart { out["shift_start"] = .string(shiftStart) }
        if let shiftHours, shiftHours != old.shiftHours { out["shift_hours"] = .number(shiftHours) }
        if uniform != old.uniform { out["uniform"] = .bool(uniform) }
        if deliver != old.deliver { out["deliver"] = .string(deliver) }
        if morning != old.morning { out["morning"] = .string(morning) }
        if let evening, evening != old.evening { out["evening"] = .string(evening) }
        var single: [String: JSONValue] = [:]
        for day in Set(overrides.keys).union(old.overrides.keys) where overrides[day] != old.overrides[day] {
            single[day] = JSONValue(overrides[day])
        }
        if !single.isEmpty { out["overrides"] = .object(single) }
        return out
    }

    /// One line for Settings: "Weekly plan · shift 07:00 for 12 h". `time` puts "07:00" in the phone's own style.
    func summary(time: (String) -> String = { $0 }) -> String {
        let days: String
        switch daySource {
        case .schedule: days = rotation == nil ? "Weekly plan" : "Rotation"
        case .calendar: days = calendar == nil ? "No calendar chosen" : "From a calendar"
        case .inferred: days = "What they usually wear"
        }
        guard let shiftStart else { return days }
        return "\(days) · shift \(time(shiftStart))" + (shiftHours.map { " for \(Self.hoursText($0)) h" } ?? "")
    }

    /// 12 → "12", 8.5 → "8.5".
    static func hoursText(_ hours: Double) -> String {
        hours.rounded() == hours ? String(Int(hours)) : String(hours)
    }

    // MARK: Plain dates (`yyyy-MM-dd`, this phone's days)

    private static func dayFormatter(_ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static func dayString(_ date: Date, timeZone: TimeZone = .current) -> String { dayFormatter(timeZone).string(from: date) }

    /// Midnight at the start of that day here, so it shows as the same day.
    static func day(_ text: String, timeZone: TimeZone = .current) -> Date? { dayFormatter(timeZone).date(from: text) }
}
