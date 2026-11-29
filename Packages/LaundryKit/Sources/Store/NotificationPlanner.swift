import Foundation
import LaundryAPI

/// One local notification the app should show or schedule.
public struct PlannedNotification: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case fit, pile, suggestion, tryon
    }

    /// Stable: the same question, outfit or garment always gets the same id.
    public var id: String
    public var kind: Kind
    public var title: String
    public var body: String
    /// The notification category (its action buttons).
    public var category: String
    public var userInfo: [String: String]
    /// nil = show now (once); otherwise the next time of day (hour, minute).
    public var at: DateComponents?

    public init(id: String, kind: Kind, title: String = "Laundry Hub", body: String, category: String,
                userInfo: [String: String], at: DateComponents? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.category = category
        self.userInfo = userInfo
        self.at = at
    }
}

/// The categories and their buttons, shared by the planner and the app.
public enum NotificationCategory {
    public static let fitTightness = "LH_FIT"
    public static let fitStillFits = "LH_FIT_CHILD"
    public static let pile = "LH_PILE"
    public static let suggestion = "LH_SUG"
    public static let suggestionPlain = "LH_SUG_PLAIN"
    public static let tryon = "LH_TRYON"

    /// The fit buttons, in the panel's order: five steps, then Skip and Pause 30 days.
    public static let fitActions: [(id: String, title: String)] = [
        ("fit.-2", "Tight"), ("fit.-1", "Snug"), ("fit.0", "Just right"), ("fit.1", "Loose"), ("fit.2", "Baggy"),
        ("fit.skip", "Skip"), ("fit.pause", "Pause 30 days"),
    ]
    public static let stillFitsActions: [(id: String, title: String)] = [
        ("fit.yes", "Yes"), ("fit.no", "No"), ("fit.skip", "Skip"),
    ]
    public static let pileActions: [(id: String, title: String)] = [("pile.closet", "Back to closet"), ("pile.laundry", "To laundry")]
    public static let suggestionActions: [(id: String, title: String)] = [("sug.wear", "Wear this"), ("sug.skip", "Skip")]
    public static let tryonActions: [(id: String, title: String)] = [("tryon.returned", "Sent back"), ("tryon.refunded", "Refunded")]
}

/// Which notifications this phone shows. Home Assistant may already send the same
/// ones to the person's companion app (a notify target in Laundry Hub's settings);
/// then the app stays quiet unless told otherwise, so nothing arrives twice.
public enum NotificationMode: String, Sendable, CaseIterable, Identifiable {
    /// Only for people Home Assistant doesn't already notify.
    case automatic
    case on
    case off
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .automatic: "Automatic"
        case .on: "Always"
        case .off: "Off"
        }
    }
}

/// Plans local notifications from synced data. Pure, so it's tested directly.
///
/// Privacy: the inputs are garment names, the server's neutral question text,
/// outfit names and try-on names. Weight, measurements, fit answers and fit
/// scores aren't inputs, so they can't appear in a notification.
public enum NotificationPlanner {
    public struct Input: Sendable {
        public var garments: [Garment]
        public var owners: [String]
        public var settings: [String: OwnerSettings]
        public var suggestions: [String: Suggestion]
        public var tryons: [String: TryonSummary]
        public var permissions: Permissions
        public var mode: NotificationMode
        public var now: Date
        public var calendar: Calendar

        public init(garments: [Garment], owners: [String], settings: [String: OwnerSettings],
                    suggestions: [String: Suggestion], tryons: [String: TryonSummary], permissions: Permissions,
                    mode: NotificationMode, now: Date = .now, calendar: Calendar = .current) {
            self.garments = garments
            self.owners = owners
            self.settings = settings
            self.suggestions = suggestions
            self.tryons = tryons
            self.permissions = permissions
            self.mode = mode
            self.now = now
            self.calendar = calendar
        }
    }

    public static func plan(_ input: Input) -> [PlannedNotification] {
        guard input.mode != .off else { return [] }
        var out: [PlannedNotification] = []
        for owner in input.owners {
            let settings = input.settings[owner] ?? OwnerSettings()
            if input.mode == .automatic, settings.hasNotifyTarget { continue }
            let mine = input.garments.filter { $0.owner == owner && $0.isActive }
            if input.permissions.hasFit, settings.fitEnabled, !settings.isFitPaused(now: input.now) {
                out += fit(mine)
            }
            if input.permissions.hasWearTracking, settings.pileReminder.enabled {
                out += pile(mine, reminder: settings.pileReminder, input: input)
            }
            if input.permissions.hasSuggestions, let schedule = settings.schedule, let time = schedule.deliveryTime {
                out += suggestion(owner: owner, input.suggestions[owner], garments: input.garments, time: time,
                                  workLabel: settings.workLabel, input: input)
            }
            if input.permissions.hasTryons, let summary = input.tryons[owner] {
                out += tryons(summary, now: input.now)
            }
        }
        return out
    }

    /// One question at a time per person (the oldest), as the Home card shows it.
    static func fit(_ garments: [Garment]) -> [PlannedNotification] {
        let asking = garments.filter { g in
            guard let q = g.v3.fitQuestion else { return false }
            return !q.isDetails && !q.text.isEmpty
        }.sorted { ($0.v3.fitQuestion?.askedAt ?? "") < ($1.v3.fitQuestion?.askedAt ?? "") }
        guard let g = asking.first, let q = g.v3.fitQuestion else { return [] }
        return [PlannedNotification(
            id: "fit|\(g.id)|\(q.askedAt ?? "")", kind: .fit, body: q.text,
            category: q.isStillFits ? NotificationCategory.fitStillFits : NotificationCategory.fitTightness,
            userInfo: ["garment_id": g.id, "owner": g.owner ?? ""]
        )]
    }

    /// The pile reminder: up to three out garments, oldest first, each with
    /// Back to closet / To laundry. Days are counted to the reminder time.
    static func pile(_ garments: [Garment], reminder: PileReminder, input: Input) -> [PlannedNotification] {
        let out = garments.filter(\.isOut).sorted { ($0.outSinceText ?? "") < ($1.outSinceText ?? "") }
        guard !out.isEmpty else { return [] }
        let (hour, minute) = reminder.hourMinute
        let fire = nextDate(hour: hour, minute: minute, after: input.now, calendar: input.calendar)
        return out.prefix(3).map { g in
            let days = HADate.parse(g.outSinceText).map { max(0, input.calendar.dateComponents([.day], from: $0, to: fire).day ?? 0) }
            let since = days.map { $0 == 0 ? "today" : $0 == 1 ? "1 day" : "\($0) days" } ?? ""
            let body = days == 0 || days == nil ? "\(g.name) is out. Back to the closet, or into the laundry?"
                : "\(g.name) has been out \(since). Back to the closet, or into the laundry?"
            return PlannedNotification(
                id: "pile|\(g.id)", kind: .pile, body: body, category: NotificationCategory.pile,
                userInfo: ["garment_id": g.id], at: DateComponents(hour: hour, minute: minute)
            )
        }
    }

    /// The morning or before-shift push. With today's outfit already known it
    /// names it and offers Wear this / Skip; otherwise it opens Home, which asks.
    static func suggestion(owner: String, _ suggestion: Suggestion?, garments: [Garment], time: (Int, Int),
                           workLabel: String, input: Input) -> [PlannedNotification] {
        let fire = nextDate(hour: time.0, minute: time.1, after: input.now, calendar: input.calendar)
        let day = dayString(fire, calendar: input.calendar)
        let byID = Dictionary(garments.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let components = DateComponents(hour: time.0, minute: time.1)
        if let suggestion, suggestion.date == day, suggestion.dayType != "away",
           let first = suggestion.outfits.first(where: { $0.response == nil }) {
            let names = first.garmentIDs.compactMap { byID[$0]?.name }
            if !names.isEmpty {
                let label = suggestion.context == "work" ? workLabel.lowercased()
                    : Suggestion.dayLabel(suggestion.context ?? suggestion.dayType).lowercased()
                return [PlannedNotification(
                    id: "sug|\(owner)", kind: .suggestion, body: "Today (\(label)): " + names.joined(separator: " + "),
                    category: NotificationCategory.suggestion,
                    userInfo: ["owner": owner, "outfit_id": first.id], at: components
                )]
            }
        }
        return [PlannedNotification(
            id: "sug|\(owner)", kind: .suggestion, body: "Today's outfit: tap to see what's clean and fits the weather.",
            category: NotificationCategory.suggestionPlain, userInfo: ["owner": owner, "open": "today"], at: components
        )]
    }

    /// Still returning after 14 days: one reminder per item.
    static func tryons(_ summary: TryonSummary, now: Date) -> [PlannedNotification] {
        summary.items.filter { $0.isOverdue(now: now) }.prefix(3).map { item in
            PlannedNotification(
                id: "tryon|\(item.id)", kind: .tryon,
                body: "Still returning \(item.name ?? "an item")\(item.store.map { " to \($0)" } ?? "")? It's been 14 days.",
                category: NotificationCategory.tryon, userInfo: ["tryon_id": item.id]
            )
        }
    }

    public static func nextDate(hour: Int, minute: Int, after now: Date, calendar: Calendar) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                          matchingPolicy: .nextTime) ?? now
    }

    static func dayString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
