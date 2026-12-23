import Foundation
import LaundryAPI

/// One local notification the app should show or schedule.
public struct PlannedNotification: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case fit, pile, suggestion, tryon, care, load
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
    /// A one-off moment (a load's wash phase or end); wins over `at`.
    public var fireDate: Date?

    public init(id: String, kind: Kind, title: String = "Laundry Hub", body: String, category: String,
                userInfo: [String: String], at: DateComponents? = nil, fireDate: Date? = nil) {
        self.fireDate = fireDate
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
    public static let care = "LH_CARE"
    public static let loadWash = "LH_LOAD_WASH"
    public static let loadDone = "LH_LOAD_DONE"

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
    /// v0.3.7: "Darks · Hang rod — right?" (Change opens the garment).
    public static let careActions: [(id: String, title: String)] = [("care.yes", "Yes"), ("care.change", "Change")]
    /// v0.3.8: the end-of-spin take-out list, and the end of the load.
    public static let loadWashActions: [(id: String, title: String)] = [("load.wash", "Wash done")]
    public static let loadDoneActions: [(id: String, title: String)] = [("load.done", "Load done")]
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
        /// v0.3.28: people who already picked what they're wearing today.
        public var dressed: Set<String>
        /// v0.3.7 / v0.3.8: zone names, each dry type's method, and the load.
        public var zoneNames: [String: String]
        public var dryMethods: [String: String]
        public var load: Load?

        public init(garments: [Garment], owners: [String], settings: [String: OwnerSettings],
                    suggestions: [String: Suggestion], tryons: [String: TryonSummary], permissions: Permissions,
                    mode: NotificationMode, now: Date = .now, calendar: Calendar = .current,
                    zoneNames: [String: String] = [:], dryMethods: [String: String] = [:], load: Load? = nil, dressed: Set<String> = []) {
            self.dressed = dressed
            self.zoneNames = zoneNames
            self.dryMethods = dryMethods
            self.load = load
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
            if input.permissions.hasCareSuggest {
                out += care(mine, zoneNames: input.zoneNames)
            }
        }
        if input.permissions.hasLoads, let load = input.load {
            out += self.load(load, input: input)
        }
        return out
    }

    /// v0.3.7: the first time a garment with suggested care reaches the laundry,
    /// "Grey hoodie: Darks · Dryer — right?" with Yes / Change. Once per garment.
    static func care(_ garments: [Garment], zoneNames: [String: String]) -> [PlannedNotification] {
        garments.filter { $0.v3.careToConfirm && $0.garmentState == .inWash }.sorted { $0.name < $1.name }.prefix(3).map { g in
            let label = [zoneNames[g.washBin], zoneNames[g.dryType]].compactMap { $0 }.joined(separator: " · ")
            let shown = label.isEmpty ? (g.v3.careSuggestion?.label ?? "") : label
            return PlannedNotification(id: "care|\(g.id)", kind: .care, body: "\(g.name): \(shown) — right?",
                                       category: NotificationCategory.care, userInfo: ["garment_id": g.id])
        }
    }

    /// v0.3.8: the load this phone started (or the household's, for an admin with no
    /// one named): what to take out when the spin ends, then "done" at the end.
    static func load(_ load: Load, input: Input) -> [PlannedNotification] {
        guard load.isRunning else { return [] }
        let mine = load.by.map(input.owners.contains) ?? input.permissions.isAdmin
        guard mine else { return [] }
        if input.mode == .automatic, let by = load.by, input.settings[by]?.hasNotifyTarget == true { return [] }
        var out: [PlannedNotification] = []
        let info = ["load_id": load.id]
        if load.phase == "washing", load.takeOutTotal > 0, let at = HADate.parse(load.washEnds), at > input.now {
            let list = takeOutList(load, dryMethods: input.dryMethods)
            let body: String
            if load.combo {
                body = "Take out before drying: \(list). The rest dries in the machine"
                    + (load.dry.label.map { " (\($0))." } ?? ".")
            } else {
                body = "Washer done. Into the dryer: \(load.machineTotal)" + (load.dry.label.map { " (\($0))" } ?? "")
                    + (list.isEmpty ? "." : ". Take out: \(list).")
            }
            out.append(PlannedNotification(id: "load|\(load.id)|wash", kind: .load, body: body,
                                           category: NotificationCategory.loadWash, userInfo: info, fireDate: at))
        }
        if load.machineTotal > 0, let at = HADate.parse(load.ends), at > input.now {
            out.append(PlannedNotification(
                id: "load|\(load.id)|done", kind: .load,
                body: "\(load.name) is done: \(load.machineTotal) clean and dry, ready to put away.",
                category: NotificationCategory.loadDone, userInfo: info, fireDate: at))
        }
        return out
    }

    /// "Dark jeans: hang (suggested); Merino tee: lay flat". Members get only their
    /// own garments; "(suggested)" marks a dry type that isn't confirmed yet.
    static func takeOutList(_ load: Load, dryMethods: [String: String]) -> String {
        if !load.takeOut.isEmpty {
            return load.takeOut.map { ref in
                "\(ref.name): \(WashScale.methodWord(ref.dryType.flatMap { dryMethods[$0] }))\(ref.suggested ? " (suggested)" : "")"
            }.joined(separator: "; ")
        }
        return load.takeOutText ?? "\(load.takeOutTotal) to hang or lay flat"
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
    /// Back to closet / To laundry. What someone has on isn't asked about (v0.3.31). Days are counted to the reminder time.
    static func pile(_ garments: [Garment], reminder: PileReminder, input: Input) -> [PlannedNotification] {
        let out = garments.filter { $0.isOut && !$0.isBeingWorn }.sorted { ($0.outSinceText ?? "") < ($1.outSinceText ?? "") }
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
        var fire = nextDate(hour: time.0, minute: time.1, after: input.now, calendar: input.calendar)
        var components = DateComponents(hour: time.0, minute: time.1)
        // v0.3.28: already dressed, so today's is skipped and the next one is tomorrow's.
        if input.dressed.contains(owner), input.calendar.isDate(fire, inSameDayAs: input.now) {
            fire = nextDate(hour: time.0, minute: time.1, after: fire, calendar: input.calendar)
            let tomorrow = input.calendar.dateComponents([.year, .month, .day], from: fire)
            components.year = tomorrow.year
            components.month = tomorrow.month
            components.day = tomorrow.day
        }
        let day = dayString(fire, calendar: input.calendar)
        let byID = Dictionary(garments.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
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
