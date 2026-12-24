import Foundation

/// The API version this app speaks (docs/app-api.md, Laundry Hub v0.2.3).

/// Known `capabilities` values. Unknown ones are kept as strings.
public enum Capability {
    public static let phoneTap = "phone_tap"
    public static let purchases = "purchases"
    public static let aiDescribe = "ai_describe"
    public static let urlImport = "url_import"
    public static let changes = "changes"
    public static let ifRev = "if_rev"
    /// v0.2.4: members enrol their own tags.
    public static let memberEnroll = "member_enroll"
    /// v0.2.6: purchase groups (quantity, history, split/merge, multi-match).
    public static let purchaseGroups = "purchase_groups"
    /// v0.2.6: purchase cards assigned to household members.
    public static let purchaseAssign = "purchase_assign"
    /// v0.2.8: garments without an NFC tag, tag attach/move/replace/remove.
    public static let untaggedGarments = "untagged_garments"
    /// Not a capability the server lists: v0.2.6 servers have `hello` whenever
    /// `api_info` carries `min_client` / `api_versions_supported`.
    public static let hello = "hello"
    /// v0.2.8: "Wore it" and the wear fields (station wears arrive in v0.3).
    public static let wearLog = "wear_log"
    // v0.3 (UI hooks only)
    public static let outState = "out_state"
    /// v0.3.0: outings (`wearing`), station wears, the pile, phone wore/wearing/out.
    public static let wearTracking = "wear_tracking"
    /// v0.3.0: fit questions (opt-in per person).
    public static let fit = "fit"
    /// v0.3.1: today's outfit suggestions and wear stats.
    public static let suggestions = "suggestions"
    /// v0.3.1: "Still want this?", lifecycle, listings.
    public static let donateSell = "donate_sell"
    /// v0.3.2: try-ons and returns.
    public static let tryons = "tryons"
    /// v0.3.4: link, screenshot and photo-first adding, drafts.
    public static let smartAdd = "smart_add"
    /// v0.3.7: suggested wash bin / dry type, confirmed later.
    public static let careSuggest = "care_suggest"
    /// v0.3.8: care fields confirmed one at a time.
    public static let careFields = "care_fields"
    /// v0.3.8: washer settings per bin, dryer settings per dry type.
    public static let washSettings = "wash_settings"
    /// v0.3.8: the washer link (Settings → Washer).
    public static let washerLink = "washer_link"
    /// v0.3.8: "Wash a bin", loads split by dry type.
    public static let loads = "loads"
    /// v0.3.9: "Pause washer" / "Resume" on a linked washer (`load/pause`).
    public static let washerPause = "washer_pause"
    /// v0.3.9: Manual after 10 minutes with the washer gone; banner and Re-detect.
    public static let washerFallback = "washer_fallback"
    /// v0.3.9: `sensor.laundry_hub_clean_to_put_away` (count, `by_person`).
    public static let cleanToPutAway = "clean_to_put_away"
    /// v0.3.9: "Whose was this?" when a try-on comes from an unassigned card.
    public static let tryonAssign = "tryon_assign"
    /// v0.3.10: `garment/assign_unowned`, washer/devices power sensors.
    public static let assignUnowned = "assign_unowned"
    /// v0.3.11: measure the drying draw (`washer/calibrate`).
    public static let calibrateDrying = "calibrate_drying"
    /// v0.3.11: `care/undo_learned` (phone-tap Undo also takes the rule back).
    public static let careUndo = "care_undo"
    /// v0.3.11: remote start only for an admin who confirms (`remote_start_allowed`).
    public static let remoteStartAdmin = "remote_start_admin"
    /// v0.3.12: `washer/power_candidates` (the power sensor picker).
    public static let powerCandidates = "power_candidates"
    /// v0.3.14: "Done, I set it" on the drying-by-hand banner (`load/dry_set`).
    public static let drySetByHand = "dry_set_by_hand"
    /// v0.3.14: `data.clean_to_put_away {total, by_person}`.
    public static let cleanCounts = "clean_counts"
    /// v0.3.15: the progress flow (`data.flow`, garments' `flow`, `garment/list {state}`).
    public static let flow = "flow"
    /// v0.3.16: purchase cards carry `review_fields` / `order_key`, `purchases/review_values`,
    /// and `new_garment` takes `owner`, `size` and `fields` (the per-card review).
    public static let purchasePrefill = "purchase_prefill"
    /// v0.3.17: every write accepts `if_rev` / `if_revs`. Before, `tryon/from_card` and
    /// other later writes refused it ("not a valid option at 'if_rev'").
    public static let ifRevAll = "if_rev_all"
    /// v0.3.18: closet suggestions on purchase cards (`review_structured.options`), brand from the store.
    public static let reviewSuggestions = "review_suggestions"
    /// v0.3.18: the review's pickers (`data.review_vocabulary`, `review_structured`, `new_garment` `review`).
    public static let structuredReview = "structured_review"
    /// v0.3.18: care symbols in the review.
    public static let careSymbols = "care_symbols"
    /// v0.3.18: `purchases/reread` (admins, purchase emails connected).
    public static let purchaseReread = "purchase_reread"
    /// v0.3.19: add, rename, delete closets (`data.closets`, `closet/*`); untagged Move to a closet.
    public static let manageClosets = "manage_closets"
    /// v0.3.19: add, rename (and recolor), delete wash bins, moving their garments first.
    public static let manageBins = "manage_bins"
    /// v0.3.20: a closet belongs to people (`people`, `closet/assign`): their default closet.
    public static let closetPeople = "closet_people"
    /// v0.3.20: `garment/standby`: any garment on the standby pile by hand (untagged too).
    public static let standbyManual = "standby_manual"
    /// v0.3.21: an untagged garment's Clean (no closet given) goes to its owner's closet.
    public static let cleanToCloset = "clean_to_closet"
    /// v0.3.29: the review's pickers on a garment's page (`garment/structured`, garment `structured`).
    public static let garmentStructured = "garment_structured"
    /// v0.3.31: what someone has on is `flow: "wearing"`, not `standby`.
    public static let flowWearing = "flow_wearing"
    /// v0.3.30: `data.units`, the units Home Assistant shows weather in.
    public static let weatherUnits = "weather_units"
    /// v0.3.28: pick what a person has on today (`wearing/set`, `data.wearing`).
    public static let wearingToday = "wearing_today"

    /// The release that first lists a capability ("Needs Laundry Hub 0.3.x").
    public static func minimumVersion(_ capability: String) -> String? {
        switch capability {
        case wearTracking, fit: "0.3.0"
        case suggestions, donateSell: "0.3.1"
        case tryons: "0.3.2"
        case smartAdd: "0.3.4"
        case careSuggest: "0.3.7"
        case careFields, washSettings, washerLink, loads: "0.3.8"
        case washerPause, washerFallback, cleanToPutAway, tryonAssign: "0.3.9"
        case assignUnowned: "0.3.10"
        case calibrateDrying, careUndo, remoteStartAdmin: "0.3.11"
        case powerCandidates: "0.3.12"
        case drySetByHand, cleanCounts: "0.3.14"
        case flow: "0.3.15"
        case purchasePrefill: "0.3.16"
        case ifRevAll: "0.3.17"
        case reviewSuggestions, structuredReview, careSymbols, purchaseReread: "0.3.18"
        case manageClosets, manageBins: "0.3.19"
        case closetPeople, standbyManual: "0.3.20"
        case cleanToCloset: "0.3.21"
        case wearingToday: "0.3.28"
        case garmentStructured: "0.3.29"
        case flowWearing: "0.3.31"
        case weatherUnits: "0.3.30"
        case untaggedGarments, wearLog: "0.2.8"
        case purchaseGroups, purchaseAssign: "0.2.6"
        case memberEnroll: "0.2.4"
        default: nil
        }
    }
}

public enum Role: String, Codable, Sendable {
    case admin, member
}

/// `laundry_hub/api_info`.
public struct APIInfo: Codable, Sendable, Hashable {
    public var apiVersion: Int
    public var integrationVersion: String
    public var wardrobeEnabled: Bool
    public var capabilities: [String]
    public var role: Role
    public var owner: String?
    /// "household" or "admins" (Configure → App access).
    public var appAccess: String?
    public var rev: Int?
    /// v0.2.6: the lowest app build (CFBundleVersion) the server accepts.
    public var minClient: Int?
    /// v0.2.6: every app API version the server can speak.
    public var apiVersionsSupported: [Int]?

    public init(apiVersion: Int, integrationVersion: String, wardrobeEnabled: Bool, capabilities: [String],
                role: Role, owner: String?, appAccess: String? = nil, rev: Int? = nil,
                minClient: Int? = nil, apiVersionsSupported: [Int]? = nil) {
        self.minClient = minClient
        self.apiVersionsSupported = apiVersionsSupported
        self.appAccess = appAccess
        self.rev = rev
        self.apiVersion = apiVersion
        self.integrationVersion = integrationVersion
        self.wardrobeEnabled = wardrobeEnabled
        self.capabilities = capabilities
        self.role = role
        self.owner = owner
    }

    enum CodingKeys: String, CodingKey {
        case apiVersion = "api_version", integrationVersion = "integration_version"
        case wardrobeEnabled = "wardrobe_enabled", capabilities, role, owner, appAccess = "app_access", rev
        case minClient = "min_client", apiVersionsSupported = "api_versions_supported"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiVersion = try c.decode(Int.self, forKey: .apiVersion)
        integrationVersion = c.lenient(.integrationVersion, "")
        wardrobeEnabled = c.lenient(.wardrobeEnabled, false)
        capabilities = c.lenient(.capabilities, [])
        role = c.lenient(.role, .admin)
        owner = c.optional(.owner)
        appAccess = c.optional(.appAccess)
        rev = c.optional(.rev)
        minClient = c.optional(.minClient)
        apiVersionsSupported = c.optional(.apiVersionsSupported)
    }

    public var isSupported: Bool { Compatibility.supportedAPIVersions.contains(apiVersion) }
    public func has(_ capability: String) -> Bool { capabilities.contains(capability) }
    /// v0.2.6+: the server answers `laundry_hub/hello`.
    public var hasHello: Bool { minClient != nil || apiVersionsSupported != nil || has(Capability.hello) }
}

/// `laundry_hub/data` (hub.snapshot + persons + v0.2.3 `rev`).
public struct Snapshot: Codable, Sendable, Hashable {
    public var rev: Int
    public var garments: [Garment]
    public var washBins: [Zone]
    public var dryTypes: [Zone]
    /// v0.3.19: closets, zone-shaped (`type: "closet"`). Empty from older servers.
    public var closets: [Zone]
    public var unknownTags: [UnknownTag]
    public var meta: SnapshotMeta

    public init(rev: Int, garments: [Garment], washBins: [Zone], dryTypes: [Zone], closets: [Zone] = [],
                unknownTags: [UnknownTag], meta: SnapshotMeta) {
        self.rev = rev
        self.garments = garments
        self.washBins = washBins
        self.dryTypes = dryTypes
        self.closets = closets
        self.unknownTags = unknownTags
        self.meta = meta
    }

    enum CodingKeys: String, CodingKey {
        case rev, garments, washBins = "wash_bins", dryTypes = "dry_types", closets, unknownTags = "unknown_tags"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rev = c.lenient(.rev, 0)
        garments = c.lossy(.garments)
        washBins = c.lossy(.washBins)
        dryTypes = c.lossy(.dryTypes)
        closets = (c.lossy(.closets) as [Zone]).map(Zone.asCloset)
        unknownTags = c.lossy(.unknownTags)
        meta = try SnapshotMeta(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rev, forKey: .rev)
        try c.encode(garments, forKey: .garments)
        try c.encode(washBins, forKey: .washBins)
        try c.encode(dryTypes, forKey: .dryTypes)
        try c.encode(closets, forKey: .closets)
        try c.encode(unknownTags, forKey: .unknownTags)
        try meta.encode(to: encoder)
    }
}

/// Everything in the snapshot that isn't a per-record collection. Purchase
/// cards are stored as records; `purchases` here keeps only the status.
public struct SnapshotMeta: Codable, Sendable, Hashable {
    public var stations: [String]
    public var lastUnknown: JSONValue?
    public var missingAfterDays: Int
    public var entryID: String?
    public var version: String?
    public var stationHealth: [StationHealth]
    public var owners: [String: OwnerSettings]
    public var wardrobe: WardrobeInfo
    public var taxonomy: Taxonomy?
    public var purchases: PurchasesInfo?
    public var persons: [Person]
    /// v0.2.3: the caller's role, as `api_info` reports it.
    public var role: Role?
    /// v0.2.8: an "Attach tag" waiting for the next unknown tap.
    public var link: TagLinkWait?
    /// v0.3.1+: the latest suggestion, wear stats and Tried & returned, per person.
    public var suggestions: [String: Suggestion] = [:]
    public var stats: [String: WardrobeStats] = [:]
    public var tryons: [String: TryonSummary] = [:]
    /// v0.3.4: bulk-add drafts (never in `garments` until kept).
    public var drafts: [Garment] = []
    /// v0.3.6: the weather entity suggestions use, and its forecast types.
    public var weather: WeatherSource?
    /// v0.3.30 (`weather_units`): the units Home Assistant shows weather in.
    public var units: WeatherUnits?
    /// v0.3.7: learned care rules (household-wide).
    public var careRules: [CareRule] = []
    /// v0.3.8: the washer link (members: mode, combo, status, profile name) and the load.
    public var washer: WasherConfig?
    public var load: Load?
    /// v0.3.9: the acting person's id (preselected in "Whose was this?"), or nil
    /// for an admin who isn't a household person.
    public var me: String?
    /// v0.3.9: active garments without an owner (they get no stats sensors).
    public var unownedGarments: Int?
    /// v0.3.14: the Clean (to put away) count (members: only their own).
    public var cleanCounts: CleanCounts?
    /// v0.3.15: the requesting user's own flow counts; nil when they aren't linked to a person.
    public var flow: FlowCounts?
    /// v0.3.18: every choice the purchase review's pickers offer (nil with the wardrobe off or before 0.3.18).
    public var reviewVocabulary: ReviewVocabulary?
    /// v0.3.28: what each person picked as worn today (people without a pick are left out).
    public var wearing: [String: WearingToday] = [:]

    public init(
        stations: [String] = Station.all, lastUnknown: JSONValue? = nil, missingAfterDays: Int = 14,
        entryID: String? = nil, version: String? = nil, stationHealth: [StationHealth] = [],
        owners: [String: OwnerSettings] = [:], wardrobe: WardrobeInfo = WardrobeInfo(),
        taxonomy: Taxonomy? = nil, purchases: PurchasesInfo? = nil, persons: [Person] = []
    ) {
        self.stations = stations
        self.lastUnknown = lastUnknown
        self.missingAfterDays = missingAfterDays
        self.entryID = entryID
        self.version = version
        self.stationHealth = stationHealth
        self.owners = owners
        self.wardrobe = wardrobe
        self.taxonomy = taxonomy
        self.purchases = purchases
        self.persons = persons
    }

    enum CodingKeys: String, CodingKey {
        case stations, lastUnknown = "last_unknown", missingAfterDays = "missing_after_days"
        case entryID = "entry_id", version, stationHealth = "station_health", owners, wardrobe, taxonomy
        case purchases, persons, role, link, suggestions, stats, tryons, drafts, weather
        case careRules = "care_rules", washer, load, me, unownedGarments = "unowned_garments"
        case cleanCounts = "clean_to_put_away", flow
        case reviewVocabulary = "review_vocabulary", wearing, units
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = c.optional(.role)
        stations = c.lenient(.stations, Station.all)
        lastUnknown = c.optional(.lastUnknown)
        missingAfterDays = c.lenient(.missingAfterDays, 14)
        entryID = c.optional(.entryID)
        version = c.optional(.version)
        stationHealth = c.lenient(.stationHealth, [])
        owners = c.lenient(.owners, [:])
        wardrobe = c.lenient(.wardrobe, WardrobeInfo())
        taxonomy = c.optional(.taxonomy)
        purchases = c.optional(.purchases)
        persons = c.lenient(.persons, [])
        link = c.optional(.link)
        suggestions = Self.lossyMap(c, .suggestions)
        stats = Self.lossyMap(c, .stats)
        tryons = Self.lossyMap(c, .tryons)
        drafts = c.lossy(.drafts)
        weather = c.optional(.weather)
        units = c.optional(.units)
        careRules = c.lossy(.careRules)
        washer = c.optional(.washer)
        load = c.optional(.load)
        me = c.optional(.me)
        unownedGarments = c.optional(.unownedGarments)
        cleanCounts = c.optional(.cleanCounts)
        flow = c.optional(.flow)
        reviewVocabulary = c.optional(.reviewVocabulary)
        wearing = Self.lossyMap(c, .wearing)
    }

    /// A per-person map where one malformed entry is skipped.
    static func lossyMap<T: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [String: T] {
        guard let raw = try? c.decodeIfPresent([String: Lossy<T>].self, forKey: key) else { return [:] }
        return raw.compactMapValues(\.value)
    }

    /// Merge the non-nil parts of a partial meta (from `changes`).
    public mutating func merge(_ json: JSONValue) {
        guard let partial = try? json.decode(PartialMeta.self) else { return }
        if let value = partial.missingAfterDays { missingAfterDays = value }
        if let value = partial.stationHealth { stationHealth = value }
        if let value = partial.owners { owners = value }
        if let value = partial.wardrobe { wardrobe = value }
        if let value = partial.taxonomy { taxonomy = value }
        if let value = partial.persons { persons = value }
        if let value = partial.version { version = value }
        if let value = partial.purchases { purchases = value }
        if let value = partial.suggestions { suggestions = value }
        if let value = partial.stats { stats = value }
        if let value = partial.tryons { tryons = value }
    }

    private struct PartialMeta: Decodable {
        var missingAfterDays: Int?
        var stationHealth: [StationHealth]?
        var owners: [String: OwnerSettings]?
        var wardrobe: WardrobeInfo?
        var taxonomy: Taxonomy?
        var persons: [Person]?
        var version: String?
        var purchases: PurchasesInfo?
        var suggestions: [String: Suggestion]?
        var stats: [String: WardrobeStats]?
        var tryons: [String: TryonSummary]?

        enum CodingKeys: String, CodingKey {
            case missingAfterDays = "missing_after_days", stationHealth = "station_health", owners
            case wardrobe, taxonomy, persons, version, purchases, suggestions, stats, tryons
        }
    }
}

/// `data.link` (v0.2.8): `{garment_id, replace, expires}` while a garment waits for a tap.
/// v0.3.0 adds `by` (who started it). A member sees someone else's session with
/// `garment_id: null`: only "waiting for <name>", not which garment.
public struct TagLinkWait: Codable, Sendable, Hashable {
    public var garmentID: String?
    public var replace: Bool
    public var expires: String?
    public var by: String?

    public init(garmentID: String?, replace: Bool = false, expires: String? = nil, by: String? = nil) {
        self.garmentID = garmentID
        self.replace = replace
        self.expires = expires
        self.by = by
    }

    enum CodingKeys: String, CodingKey { case garmentID = "garment_id", replace, expires, by }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        garmentID = c.optional(.garmentID)
        replace = c.lenient(.replace, false)
        expires = c.optional(.expires)
        by = c.optional(.by)
    }
}

/// Record kinds used by `rev`, tombstones and the cache.
public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case garment, zone, unknownTag = "unknown_tag", purchaseCard = "purchase"
}

public struct Tombstone: Codable, Sendable, Hashable {
    public var id: String
    public var kind: RecordKind
    public var rev: Int
    public var deleted: Bool

    public init(id: String, kind: RecordKind, rev: Int) {
        self.id = id
        self.kind = kind
        self.rev = rev
        deleted = true
    }

    enum CodingKeys: String, CodingKey { case id, kind, rev, deleted }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let raw = try c.decode(String.self, forKey: .kind)
        guard let kind = RecordKind(rawValue: raw == "purchase_card" ? "purchase" : raw) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown kind \(raw)")
        }
        self.kind = kind
        rev = c.lenient(.rev, 0)
        deleted = c.lenient(.deleted, true)
    }
}

/// `laundry_hub/changes {since_rev}`.
public struct Changes: Codable, Sendable, Hashable {
    public var reset: Bool
    public var rev: Int
    public var garments: [Garment]
    public var zones: [Zone]
    public var unknownTags: [UnknownTag]
    public var purchaseCards: [PurchaseCard]
    public var tombstones: [Tombstone]
    /// Snapshot-level fields the server chose to include (station health,
    /// purchase status, …). Merged into the cached meta when present.
    public var meta: JSONValue?

    public init(reset: Bool = false, rev: Int, garments: [Garment] = [], zones: [Zone] = [],
                unknownTags: [UnknownTag] = [], purchaseCards: [PurchaseCard] = [],
                tombstones: [Tombstone] = [], meta: JSONValue? = nil) {
        self.reset = reset
        self.rev = rev
        self.garments = garments
        self.zones = zones
        self.unknownTags = unknownTags
        self.purchaseCards = purchaseCards
        self.tombstones = tombstones
        self.meta = meta
    }

    enum CodingKeys: String, CodingKey {
        case reset, rev, garments, zones, washBins = "wash_bins", dryTypes = "dry_types", closets
        case unknownTags = "unknown_tags", purchaseCards = "purchases", tombstones = "deleted", meta
        case legacyCards = "purchase_cards", legacyTombstones = "tombstones"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reset = c.lenient(.reset, false)
        rev = c.lenient(.rev, 0)
        garments = c.lossy(.garments)
        // Zones may come as one list or split like the snapshot.
        zones = c.lossy(.zones) + c.lossy(.washBins) + c.lossy(.dryTypes)
            + (c.lossy(.closets) as [Zone]).map(Zone.asCloset)  // v0.3.19: closets are zones here
        unknownTags = c.lossy(.unknownTags)
        purchaseCards = c.lossy(.purchaseCards) + c.lossy(.legacyCards)
        // Unknown kinds (added by a newer server) are skipped, not fatal.
        // v0.3.19: a deleted closet ("closet") is a zone here.
        tombstones = (c.lenient(.tombstones, [JSONValue]()) + c.lenient(.legacyTombstones, [JSONValue]()))
            .map { stone in
                guard case .object(var o) = stone, o["kind"]?.stringValue == "closet" else { return stone }
                o["kind"] = .string(RecordKind.zone.rawValue)
                return .object(o)
            }
            .compactMap { try? $0.decode(Tombstone.self) }
        meta = c.optional(.meta)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(reset, forKey: .reset)
        try c.encode(rev, forKey: .rev)
        try c.encode(garments, forKey: .garments)
        try c.encode(zones, forKey: .zones)
        try c.encode(unknownTags, forKey: .unknownTags)
        try c.encode(purchaseCards, forKey: .purchaseCards)
        try c.encode(tombstones, forKey: .tombstones)
        try c.encodeIfPresent(meta, forKey: .meta)
    }
}

// MARK: - Taps

/// One of `available_actions`: `put_away:<closet>`, `in_wash:<bin>`,
/// `drying:<dry_type>`; v0.3.0 adds `wore`, `wearing` and `out`.
public struct TapAction: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var label: String?

    public init(id: String, label: String? = nil) {
        self.id = id
        self.label = label
    }

    public init(from decoder: any Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            id = text
            label = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = c.optional(.label)
    }

    public var kind: String { String(id.split(separator: ":", maxSplits: 1).first ?? "") }
    /// v0.3.0 wear actions (shown apart from the moves).
    public var isWearAction: Bool { ["wore", "wearing", "out"].contains(kind) }
    public var target: String? {
        let parts = id.split(separator: ":", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : nil
    }

    /// "Put away in Closet 1", "Into Darks", "Hang rod".
    public func title(zones: [Zone]) -> String {
        if let label, !label.isEmpty { return label }
        let zoneName = zones.first(where: { $0.id == target })?.name ?? target ?? ""
        switch kind {
        case "put_away": return "Put away in \(Station.label(target))"
        case "in_wash": return "Into \(zoneName)"
        case "drying": return zoneName.isEmpty ? "Drying" : zoneName
        case "wore": return "Wore it"
        case "wearing": return "Wearing"
        case "out": return "Out (could wear again)"
        default: return id
        }
    }

    public var symbol: String {
        switch kind {
        case "put_away": "cabinet"
        case "in_wash": "washer"
        case "drying": "wind"
        case "wore": "checkmark.circle"
        case "wearing": "figure.walk"
        case "out": "tray"
        default: "hand.tap"
        }
    }
}

/// `laundry_hub/tap` result.
public struct TapResult: Codable, Sendable, Hashable {
    public var uid: String
    public var known: Bool
    public var garment: Garment?
    public var availableActions: [TapAction]
    public var applied: String?
    public var eventType: String?
    public var `repeat`: Bool
    public var rev: Int?
    /// v0.2.8: this tap completed a pending "Attach tag" (`garment/attach_tag` without uid).
    public var linked: Bool
    /// v0.2.4: a member may enrol this unknown tag.
    public var canEnroll: Bool

    public init(uid: String, known: Bool, garment: Garment? = nil, availableActions: [TapAction] = [],
                applied: String? = nil, eventType: String? = nil, repeat: Bool = false, rev: Int? = nil,
                linked: Bool = false, canEnroll: Bool = false) {
        self.linked = linked
        self.canEnroll = canEnroll
        self.eventType = eventType
        self.repeat = `repeat`
        self.uid = uid
        self.known = known
        self.garment = garment
        self.availableActions = availableActions
        self.applied = applied
        self.rev = rev
    }

    enum CodingKeys: String, CodingKey {
        case uid, known, garment, availableActions = "available_actions", applied, action, rev
        case eventType = "event_type", `repeat`, linked, canEnroll = "can_enroll"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        garment = c.optional(.garment)
        uid = c.lenient(.uid, garment?.uids.first ?? "")
        known = c.optional(.known) ?? (garment != nil)
        availableActions = c.lenient(.availableActions, [])
        applied = c.optional(.applied) ?? c.optional(.action)
        eventType = c.optional(.eventType)
        `repeat` = c.lenient(.repeat, false)
        rev = c.optional(.rev)
        linked = c.lenient(.linked, false)
        canEnroll = c.lenient(.canEnroll, false)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uid, forKey: .uid)
        try c.encode(known, forKey: .known)
        try c.encodeIfPresent(garment, forKey: .garment)
        try c.encode(availableActions, forKey: .availableActions)
        try c.encodeIfPresent(applied, forKey: .applied)
        try c.encodeIfPresent(eventType, forKey: .eventType)
        try c.encode(`repeat`, forKey: .repeat)
        try c.encodeIfPresent(rev, forKey: .rev)
        try c.encode(linked, forKey: .linked)
        try c.encode(canEnroll, forKey: .canEnroll)
    }
}

/// A `subscribe` event. v0.2.2 sends `{changed: true}` and `{tap: {...}}`;
/// v0.2.3 adds `rev` to every event and may inline the changed records.
public struct LaundryEvent: Sendable, Hashable {
    public var rev: Int?
    public var changed: Bool
    public var tap: LiveTap?
    public var changes: Changes?

    public init(json: JSONValue) {
        rev = json["rev"]?.intValue
        changed = json["changed"]?.boolValue ?? false
        tap = (try? json["tap"]?.decode(LiveTap.self)) ?? nil
        if json["garments"] != nil || json["tombstones"] != nil || json["zones"] != nil {
            changes = try? json.decode(Changes.self)
        }
    }
}

/// A station or phone tap pushed live (`tap` event).
public struct LiveTap: Codable, Sendable, Hashable, Identifiable {
    public var eventType: String
    public var uid: String
    public var station: String
    public var garmentID: String?
    public var name: String?
    public var zone: String?
    public var time: String
    public var id: String { "\(uid)@\(time)" }

    enum CodingKeys: String, CodingKey {
        case eventType = "event_type", uid, station, garmentID = "garment_id", name, zone, time
    }

    public init(eventType: String, uid: String, station: String, garmentID: String? = nil,
                name: String? = nil, zone: String? = nil, time: String) {
        self.eventType = eventType
        self.uid = uid
        self.station = station
        self.garmentID = garmentID
        self.name = name
        self.zone = zone
        self.time = time
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventType = c.lenient(.eventType, "unknown")
        uid = c.lenient(.uid, "")
        station = c.lenient(.station, "")
        garmentID = c.optional(.garmentID)
        name = c.optional(.name)
        zone = c.optional(.zone)
        time = c.lenient(.time, HADate.string(.now))
    }

    public var isUnknown: Bool { eventType == "unknown" }
}

// MARK: - Import

/// `laundry_hub/import_product_url` preview.
public struct ImportPreview: Codable, Sendable, Hashable {
    public var token: String
    public var name: String?
    public var brand: String?
    public var size: GarmentSize?
    public var purchase: PurchaseInfo?
    public var colors: [NamedColor]?
    public var material: [String]?
    public var productTitle: String?
    public var images: [String]

    enum CodingKeys: String, CodingKey {
        case token, name, brand, size, purchase, colors, material, productTitle = "product_title", images
    }

    public init(token: String, name: String? = nil, brand: String? = nil, size: GarmentSize? = nil,
                purchase: PurchaseInfo? = nil, colors: [NamedColor]? = nil, material: [String]? = nil,
                productTitle: String? = nil, images: [String] = []) {
        self.token = token
        self.name = name
        self.brand = brand
        self.size = size
        self.purchase = purchase
        self.colors = colors
        self.material = material
        self.productTitle = productTitle
        self.images = images
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = try c.decode(String.self, forKey: .token)
        name = c.optional(.name)
        brand = c.optional(.brand)
        size = c.optional(.size)
        purchase = c.optional(.purchase)
        colors = c.optional(.colors)
        material = c.optional(.material)
        productTitle = c.optional(.productTitle)
        images = c.lenient(.images, [])
    }

    /// Field names `import/apply` accepts for this preview.
    public var availableFields: [String] {
        var out: [String] = []
        if name != nil { out.append("name") }
        if brand != nil { out.append("brand") }
        if size != nil { out.append("size") }
        if purchase != nil { out.append("purchase") }
        if colors?.isEmpty == false { out.append("colors") }
        if material?.isEmpty == false { out.append("material") }
        return out
    }
}
