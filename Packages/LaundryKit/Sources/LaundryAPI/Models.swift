import Foundation

// Models mirror the server's views (hub.garment_view, zone_view, purchases.view,
// snapshot) in Laundry Hub v0.2.2 plus the v0.2.3 `rev` / `updated_at` fields.
// Decoding is lenient: missing keys get the server's defaults, unknown keys are
// ignored, so adding fields on the server never breaks the app.

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }

    func optional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    /// A list where one malformed record is skipped instead of emptying the
    /// whole list (a newer server may send a shape this build doesn't know).
    func lossy<T: Decodable>(_ key: Key) -> [T] {
        guard let items = try? decodeIfPresent([Lossy<T>].self, forKey: key) else { return [] }
        let values = items.compactMap(\.value)
        if values.count < items.count { DecodeIssues.record(dropped: items.count - values.count, of: String(describing: T.self)) }
        return values
    }
}

/// Decodes one element, or nil when it doesn't fit.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
}

/// Records skipped by lossy decoding, so the app can log them and offer an update.
///
/// A caller that wants only its own decode's tally runs it inside `collect`: the
/// count is task-local, so parallel decodes (other reads, other test suites) can't
/// add to it or reset it. Outside `collect` it goes to the process-wide tally.
public enum DecodeIssues {
    public final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var _count = 0
        private var _lastKind: String?
        public init() {}
        public var count: Int { lock.withLock { _count } }
        public var lastKind: String? { lock.withLock { _lastKind } }
        func add(_ dropped: Int, _ kind: String) {
            lock.withLock {
                _count += dropped
                _lastKind = kind
            }
        }
    }

    @TaskLocal static var current: Tally?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    nonisolated(unsafe) private static var lastKind: String?

    static func record(dropped: Int, of kind: String) {
        if let tally = current {
            tally.add(dropped, kind)
            return
        }
        lock.withLock {
            count += dropped
            lastKind = kind
        }
    }

    /// Runs `body` with its own tally and returns what it dropped.
    public static func collect<T>(_ body: () throws -> T) rethrows -> (T, Tally) {
        let tally = Tally()
        let value = try $current.withValue(tally) { try body() }
        return (value, tally)
    }

    public static func collect<T>(isolation: isolated (any Actor)? = #isolation,
                                  _ body: () async throws -> T) async rethrows -> (T, Tally) {
        let tally = Tally()
        let value = try await $current.withValue(tally, operation: { try await body() }, isolation: isolation)
        return (value, tally)
    }

    /// Takes and resets the tally: (records dropped, last record type).
    public static func drain() -> (Int, String?) {
        lock.withLock {
            defer { count = 0; lastKind = nil }
            return (count, lastKind)
        }
    }
}

// MARK: - Constants (const.py)

public enum GarmentState: String, Sendable, CaseIterable {
    case new, putAway = "put_away", inWash = "in_wash", drying
    /// v0.3.0: taken out of the closet (`out` says whether it's on the pile).
    case wearing
}

public enum Station {
    public static let laundry = "laundry"
    public static let closet1 = "closet_1"
    public static let closet2 = "closet_2"
    /// The two closets every server had before 0.3.19 (and the tap stations).
    public static let defaultClosets = [closet1, closet2]
    public static let all = [laundry, closet1, closet2]

    /// v0.3.19: every closet id starts with `closet_` (seeded or added).
    public static func isCloset(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.hasPrefix("closet_") && id.count > 7
    }

    /// v0.3.19: the closets the store last saw, in order (`setClosets`).
    public static var closets: [String] { directory.ids }
    /// The closet's name as the server has it ("Closet 1" until renamed).
    public static func closetName(_ id: String) -> String { directory.name(id) }
    /// Called by the store whenever closets change, so labels everywhere follow renames.
    public static func setClosets(_ list: [(id: String, name: String)]) { directory.set(list) }

    private static let directory = ClosetDirectory()

    public static func label(_ id: String?) -> String {
        switch id {
        case laundry: "Laundry room"
        case let id? where isCloset(id): closetName(id)
        case let id? where id.hasPrefix("phone:"): "iPhone (\(id.dropFirst(6)))"
        case let id?: id
        case nil: "—"
        }
    }
}

/// Closet names shared by every label (thread-safe; the store writes, views read).
final class ClosetDirectory: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(id: String, name: String)] = [(Station.closet1, "Closet 1"), (Station.closet2, "Closet 2")]

    var ids: [String] { lock.withLock { list.map(\.id) } }

    func name(_ id: String) -> String {
        lock.withLock {
            if let found = list.first(where: { $0.id == id }) { return found.name }
            switch id {
            case Station.closet1: return "Closet 1"
            case Station.closet2: return "Closet 2"
            default: return "Deleted closet"
            }
        }
    }

    func set(_ new: [(id: String, name: String)]) {
        guard !new.isEmpty else { return }
        lock.withLock { list = new }
    }
}

/// Location keys used by the Closet filter and `garment/set_location`.
public enum LocationKey: String, Sendable, CaseIterable, Identifiable {
    case closet1 = "closet_1", closet2 = "closet_2", inWash = "in_wash", drying, new, missing
    /// v0.2.8: an untagged garment that's clean (put away, no station has seen it).
    case clean
    /// v0.3.0: out of the closet (wearing, or on the pile).
    case wearing
    /// v0.3.8: machine-dried by a load: clean, at the laundry, not put away yet.
    case toPutAway = "laundry"
    public var id: String { rawValue }
    /// The two seeded closets (v0.3.19: the store's `closets` lists every closet).
    public var isCloset: Bool { self == .closet1 || self == .closet2 }

    public var label: String {
        switch self {
        case .closet1, .closet2: Station.closetName(rawValue)
        case .inWash: "In wash"
        case .drying: "Drying"
        case .new: "Not placed"
        case .missing: "Missing"
        case .clean: "Clean"
        case .wearing: "Out"
        case .toPutAway: "Clean (to put away)"
        }
    }

    /// Locations accepted by `garment/set_location` (services.LOCATION_CHOICES).
    public static let settable: [LocationKey] = [.closet1, .closet2, .inWash, .drying]
}

// MARK: - Garment

public struct LastSeen: Codable, Sendable, Hashable {
    public var time: String
    public var station: String?

    public init(time: String, station: String?) {
        self.time = time
        self.station = station
    }
}

public struct RecentTap: Codable, Sendable, Hashable {
    public var time: String
    public var station: String
    public var event: String
    public var mode: String?
    public var `repeat`: Bool

    public init(time: String, station: String, event: String, mode: String? = nil, repeat: Bool = false) {
        self.time = time
        self.station = station
        self.event = event
        self.mode = mode
        self.repeat = `repeat`
    }

    enum CodingKeys: String, CodingKey { case time, station, event, mode, `repeat` }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = c.lenient(.time, "")
        station = c.lenient(.station, "")
        event = c.lenient(.event, "")
        mode = c.optional(.mode)
        `repeat` = c.lenient(.repeat, false)
    }

    public var date: Date? { HADate.parse(time) }
}

public struct PhotoURL: Codable, Sendable, Hashable {
    public var name: String
    public var full: String
    public var thumb: String

    public init(name: String, full: String, thumb: String) {
        self.name = name
        self.full = full
        self.thumb = thumb
    }
}

public struct GarmentSize: Codable, Sendable, Hashable {
    public var label: String?
    public var system: String?
    public var cut: String?
    public var brandSizeNote: String?
    /// 0.3.18 picker extras. Kept so saving the Size editor never drops them (1.18 fix:
    /// before, a save lost a size's length, waist × inseam, country, shoe sizing and width).
    public var kind: String?
    public var length: String?
    public var region: String?
    public var gender: String?
    public var width: String?
    public var waist: Int?
    public var inseam: Int?

    public init(label: String? = nil, system: String? = nil, cut: String? = nil, brandSizeNote: String? = nil) {
        self.label = label
        self.system = system
        self.cut = cut
        self.brandSizeNote = brandSizeNote
    }

    enum CodingKeys: String, CodingKey {
        case label, system, cut, brandSizeNote = "brand_size_note"
        case kind, length, region, gender, width, waist, inseam
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = c.optional(.label)
        system = c.optional(.system)
        cut = c.optional(.cut)
        brandSizeNote = c.optional(.brandSizeNote)
        kind = c.optional(.kind)
        length = c.optional(.length)
        region = c.optional(.region)
        gender = c.optional(.gender)
        width = c.optional(.width)
        waist = c.optional(.waist) ?? (c.optional(.waist) as Double?).map { Int($0) }
        inseam = c.optional(.inseam) ?? (c.optional(.inseam) as Double?).map { Int($0) }
    }
}

public struct PurchaseInfo: Codable, Sendable, Hashable {
    public var store: String?
    public var purchasedOn: String?
    public var price: Double?
    public var currency: String?
    public var productURL: String?
    public var orderRef: String?
    public var source: String?

    public init(
        store: String? = nil, purchasedOn: String? = nil, price: Double? = nil, currency: String? = nil,
        productURL: String? = nil, orderRef: String? = nil, source: String? = nil
    ) {
        self.store = store
        self.purchasedOn = purchasedOn
        self.price = price
        self.currency = currency
        self.productURL = productURL
        self.orderRef = orderRef
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case store, purchasedOn = "purchased_on", price, currency, productURL = "product_url"
        case orderRef = "order_ref", source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        store = c.optional(.store)
        purchasedOn = c.optional(.purchasedOn)
        price = c.optional(.price) ?? (c.optional(.price) as String?).flatMap(Double.init)
        currency = c.optional(.currency)
        productURL = c.optional(.productURL)
        orderRef = c.optional(.orderRef)
        source = c.optional(.source)
    }

    public var isEmpty: Bool {
        store == nil && purchasedOn == nil && price == nil && productURL == nil && orderRef == nil
    }
}

public struct NamedColor: Codable, Sendable, Hashable {
    public var name: String
    public var hex: String

    public init(name: String, hex: String) {
        self.name = name
        self.hex = hex
    }
}

/// taxonomy.DESCRIPTION_FIELDS. Every field may be null.
public struct GarmentDescription: Codable, Sendable, Hashable {
    public var type: String?
    public var subtype: String?
    public var colors: [NamedColor]?
    public var pattern: String?
    public var sleeveLength: String?
    public var neckline: String?
    public var length: String?
    public var fit: String?
    public var rise: String?
    public var material: [String]?
    public var formality: Int?
    public var warmth: Int?
    public var seasons: [String]?
    public var occasions: [String]?
    public var styleTags: [String]?
    public var summary: String?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case type, subtype, colors, pattern, sleeveLength = "sleeve_length", neckline, length, fit, rise
        case material, formality, warmth, seasons, occasions, styleTags = "style_tags", summary
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.optional(.type)
        subtype = c.optional(.subtype)
        colors = c.optional(.colors)
        pattern = c.optional(.pattern)
        sleeveLength = c.optional(.sleeveLength)
        neckline = c.optional(.neckline)
        length = c.optional(.length)
        fit = c.optional(.fit)
        rise = c.optional(.rise)
        material = c.optional(.material)
        formality = c.optional(.formality) ?? (c.optional(.formality) as Double?).map { Int($0) }
        warmth = c.optional(.warmth) ?? (c.optional(.warmth) as Double?).map { Int($0) }
        seasons = c.optional(.seasons)
        occasions = c.optional(.occasions)
        styleTags = c.optional(.styleTags)
        summary = c.optional(.summary)
    }

    /// Values for a facet, always as strings (closet.js `values`).
    public func values(_ field: String) -> [String] {
        switch field {
        case "type": type.map { [$0] } ?? []
        case "subtype": subtype.map { [$0] } ?? []
        case "colors": (colors ?? []).map(\.name)
        case "pattern": pattern.map { [$0] } ?? []
        case "sleeve_length": sleeveLength.map { [$0] } ?? []
        case "neckline": neckline.map { [$0] } ?? []
        case "length": length.map { [$0] } ?? []
        case "fit": fit.map { [$0] } ?? []
        case "rise": rise.map { [$0] } ?? []
        case "material": material ?? []
        case "seasons": seasons ?? []
        case "occasions": occasions ?? []
        case "style_tags": styleTags ?? []
        case "summary": summary.map { [$0] } ?? []
        case "formality": formality.map { [String($0)] } ?? []
        case "warmth": warmth.map { [String($0)] } ?? []
        default: []
        }
    }

    public func scale(_ field: String) -> Int? {
        field == "formality" ? formality : field == "warmth" ? warmth : nil
    }

    /// Set a field from a JSON value (used for optimistic local edits).
    public mutating func set(_ field: String, _ value: JSONValue) {
        let str = value.stringValue
        let list = value.arrayValue?.compactMap(\.stringValue)
        switch field {
        case "type": type = str
        case "subtype": subtype = str
        case "colors":
            colors = value.arrayValue?.compactMap { item -> NamedColor? in
                if let name = item.stringValue { return NamedColor(name: name, hex: Taxonomy.colorHex(name)) }
                if let name = item["name"]?.stringValue {
                    return NamedColor(name: name, hex: item["hex"]?.stringValue ?? Taxonomy.colorHex(name))
                }
                return nil
            }
        case "pattern": pattern = str
        case "sleeve_length": sleeveLength = str
        case "neckline": neckline = str
        case "length": length = str
        case "fit": fit = str
        case "rise": rise = str
        case "material": material = list
        case "formality": formality = value.intValue
        case "warmth": warmth = value.intValue
        case "seasons": seasons = list
        case "occasions": occasions = list
        case "style_tags": styleTags = list
        case "summary": summary = str
        default: break
        }
    }

    /// JSON for one field (what `garment/describe_fields` expects).
    public func json(_ field: String) -> JSONValue {
        switch field {
        case "colors": .array((colors ?? []).map { .string($0.name) })
        case "formality": JSONValue(formality)
        case "warmth": JSONValue(warmth)
        case "material", "seasons", "occasions", "style_tags":
            values(field).isEmpty ? .null : JSONValue(values(field))
        default: JSONValue(values(field).first)
        }
    }
}

public struct Garment: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var uids: [String]
    public var name: String
    public var owner: String?
    public var washBin: String
    public var dryType: String
    public var notes: String
    public var photos: [String]
    public var state: String
    public var location: String?
    public var lastSeen: LastSeen?
    public var lastLaundryTap: String?
    public var created: String
    public var recentTaps: [RecentTap]
    public var lifecycle: String
    public var missing: Bool
    public var photoURLs: [PhotoURL]?
    // Wardrobe (only when the wardrobe is on)
    public var brand: String?
    public var size: GarmentSize?
    public var purchase: PurchaseInfo?
    public var description: GarmentDescription?
    public var descriptionProvenance: [String: String]
    public var descriptionConfidence: [String: Double]
    public var descriptionAI: [String: JSONValue]
    public var descriptionModel: String?
    public var descriptionUpdated: String?
    public var wearFor: String
    public var uniform: Bool
    public var needsReview: Bool
    // v0.2.3 sync
    public var rev: Int?
    public var updatedAt: String?
    // v0.3 hooks (shown only when the server sends them)
    public var outSince: String?
    /// v0.2.8: `tap` or `manual`, when, and how far to trust the state (0…1).
    public var stateSource: String?
    public var stateUpdated: String?
    public var stateConfidence: Double?
    /// v0.2.8 wear log: entries counted, the latest, and set until the laundry state next changes.
    public var wearCount: Int
    public var lastWorn: String?
    public var wornSince: String?
    /// v0.3.0–v0.3.4 fields (outings, fit, suggestions, listing, store page, try-ons).
    public var v3: GarmentV3 = GarmentV3()

    public init(
        id: String, uids: [String], name: String, owner: String? = nil, washBin: String, dryType: String,
        notes: String = "", photos: [String] = [], state: String = GarmentState.new.rawValue,
        location: String? = nil, lastSeen: LastSeen? = nil, lastLaundryTap: String? = nil,
        created: String = HADate.string(.now), recentTaps: [RecentTap] = [], lifecycle: String = "active",
        missing: Bool = false, photoURLs: [PhotoURL]? = nil, brand: String? = nil, size: GarmentSize? = nil,
        purchase: PurchaseInfo? = nil, description: GarmentDescription? = nil,
        descriptionProvenance: [String: String] = [:], descriptionConfidence: [String: Double] = [:],
        descriptionAI: [String: JSONValue] = [:], descriptionModel: String? = nil,
        descriptionUpdated: String? = nil, wearFor: String = "any", uniform: Bool = false,
        needsReview: Bool = false, rev: Int? = nil, updatedAt: String? = nil, outSince: String? = nil,
        stateSource: String? = nil, stateUpdated: String? = nil, stateConfidence: Double? = nil,
        wearCount: Int = 0, lastWorn: String? = nil, wornSince: String? = nil
    ) {
        self.id = id
        self.uids = uids
        self.name = name
        self.owner = owner
        self.washBin = washBin
        self.dryType = dryType
        self.notes = notes
        self.photos = photos
        self.state = state
        self.location = location
        self.lastSeen = lastSeen
        self.lastLaundryTap = lastLaundryTap
        self.created = created
        self.recentTaps = recentTaps
        self.lifecycle = lifecycle
        self.missing = missing
        self.photoURLs = photoURLs
        self.brand = brand
        self.size = size
        self.purchase = purchase
        self.description = description
        self.descriptionProvenance = descriptionProvenance
        self.descriptionConfidence = descriptionConfidence
        self.descriptionAI = descriptionAI
        self.descriptionModel = descriptionModel
        self.descriptionUpdated = descriptionUpdated
        self.wearFor = wearFor
        self.uniform = uniform
        self.needsReview = needsReview
        self.rev = rev
        self.updatedAt = updatedAt
        self.outSince = outSince
        self.stateSource = stateSource
        self.stateUpdated = stateUpdated
        self.stateConfidence = stateConfidence
        self.wearCount = wearCount
        self.lastWorn = lastWorn
        self.wornSince = wornSince
    }

    enum CodingKeys: String, CodingKey {
        case id, uids, name, owner, washBin = "wash_bin", dryType = "dry_type", notes, photos, state
        case location, lastSeen = "last_seen", lastLaundryTap = "last_laundry_tap", created
        case recentTaps = "recent_taps", lifecycle, missing, photoURLs = "photo_urls", brand, size
        case purchase, description, descriptionProvenance = "description_provenance"
        case descriptionConfidence = "description_confidence", descriptionAI = "description_ai"
        case descriptionModel = "description_model", descriptionUpdated = "description_updated"
        case wearFor = "wear_for", uniform, needsReview = "needs_review", rev, updatedAt = "updated_at"
        case outSince = "out_since"
        case stateSource = "state_source", stateUpdated = "state_updated"
        case stateConfidence = "state_confidence", wearCount = "wear_count", lastWorn = "last_worn", wornSince = "worn_since"
        case v3
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // v0.2.8: `uids` may be empty (an untagged garment); a null or missing list is
        // the same. A lone `uid` (null allowed) is accepted too. The identity is always `id`.
        uids = c.lenient(.uids, [String]())
        if uids.isEmpty, let extra = try? decoder.container(keyedBy: ExtraKeys.self),
           let single: String = extra.optional(.uid), !single.isEmpty {
            uids = [single]
        }
        name = c.lenient(.name, "")
        owner = c.optional(.owner)
        washBin = c.lenient(.washBin, "")
        dryType = c.lenient(.dryType, "")
        notes = c.lenient(.notes, "")
        photos = c.lenient(.photos, [])
        state = c.lenient(.state, GarmentState.new.rawValue)
        location = c.optional(.location)
        lastSeen = c.optional(.lastSeen)
        lastLaundryTap = c.optional(.lastLaundryTap)
        created = c.lenient(.created, "")
        recentTaps = c.lenient(.recentTaps, [])
        lifecycle = c.lenient(.lifecycle, "active")
        missing = c.lenient(.missing, false)
        photoURLs = c.optional(.photoURLs)
        brand = c.optional(.brand)
        size = c.optional(.size)
        purchase = c.optional(.purchase)
        description = c.optional(.description)
        descriptionProvenance = c.lenient(.descriptionProvenance, [:])
        descriptionConfidence = c.lenient(.descriptionConfidence, [:])
        descriptionAI = c.lenient(.descriptionAI, [:])
        descriptionModel = c.optional(.descriptionModel)
        descriptionUpdated = c.optional(.descriptionUpdated)
        wearFor = c.lenient(.wearFor, "any")
        uniform = c.lenient(.uniform, false)
        needsReview = c.lenient(.needsReview, false)
        rev = c.optional(.rev)
        updatedAt = c.optional(.updatedAt)
        outSince = c.optional(.outSince)
        stateSource = c.optional(.stateSource)
        stateUpdated = c.optional(.stateUpdated)
        stateConfidence = c.optional(.stateConfidence)
        wearCount = c.lenient(.wearCount, 0)
        lastWorn = c.optional(.lastWorn)
        wornSince = c.optional(.wornSince)
        // The cache stores the extras under `v3`; the server sends them flat.
        v3 = c.optional(.v3) ?? (try? GarmentV3(from: decoder)) ?? GarmentV3()
    }

    public var isActive: Bool { lifecycle == "active" }
    /// v0.2.8: a garment without an NFC tag (wardrobe only).
    public var isTagged: Bool { !uids.isEmpty }

    /// Decode-only keys (not stored): a lone `uid`, possibly null.
    enum ExtraKeys: String, CodingKey { case uid }
    public var garmentState: GarmentState { GarmentState(rawValue: state) ?? .new }

    /// v0.3.19: where it is for filters and labels: a closet's id when put away in
    /// any closet (added ones too), else the `locationKey`.
    public var placeKey: String {
        if garmentState == .putAway, Station.isCloset(location), let location { return location }
        return locationKey.rawValue
    }

    /// v0.3.19: the place's words: a closet's current name, else the `locationKey` label.
    public var placeLabel: String {
        if garmentState == .putAway, Station.isCloset(location), let location { return Station.closetName(location) }
        return locationKey.label
    }

    /// closet.js `locKey`.
    public var locationKey: LocationKey {
        switch garmentState {
        case .putAway: LocationKey(rawValue: location ?? "") ?? (isTagged ? .new : .clean)
        case .inWash: .inWash
        case .drying: .drying
        case .new: .new
        case .wearing: .wearing
        }
    }

    /// v0.3.0: out of the closet. `v3.out.pile` = "Out" (could wear again), else "Wearing".
    public var isOut: Bool { garmentState == .wearing }
    /// "Wearing" or "Out" (components.md status badge).
    public var outLabel: String? { isOut ? (v3.out?.pile == true ? "Out" : "Wearing") : nil }
    /// When it left the closet (`out.since`, or the older `out_since`).
    public var outSinceText: String? { v3.out?.since ?? outSince }
    public var isDraft: Bool { lifecycle == Lifecycle.draft }

    public var coverThumbURL: String? { photoURLs?.first?.thumb }

    /// When the garment was last tapped into drying (Home "oldest" hint).
    public var dryingSince: Date? {
        recentTaps.last(where: { $0.event == "drying" })?.date
    }

    /// The description field is locked (set by hand; Re-describe keeps it).
    public func isLocked(_ field: String) -> Bool { descriptionProvenance[field] == "user" }
}

// MARK: - Zones, tags, stations

public struct Zone: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var type: String
    public var name: String
    public var color: [Int]
    public var lightEntity: String?
    public var order: Int
    public var usage: Int
    public var rev: Int?
    /// v0.3.8: washer settings (bins) or dryer settings (dry types), raw so
    /// both kinds fit; `washSettings` / `drySettings` read them.
    public var settings: JSONValue?
    /// v0.3.8: one line, "Normal · Cold · Medium spin" or "Hang on a hanger…".
    public var summary: String?
    /// v0.3.20 (`closet_people`): closets only. Whose default closet it is (person entity ids).
    public var people: [String]

    public init(id: String, type: String, name: String, color: [Int], lightEntity: String? = nil,
                order: Int = 0, usage: Int = 0, rev: Int? = nil, settings: JSONValue? = nil, summary: String? = nil,
                people: [String] = []) {
        self.people = people
        self.settings = settings
        self.summary = summary
        self.id = id
        self.type = type
        self.name = name
        self.color = color
        self.lightEntity = lightEntity
        self.order = order
        self.usage = usage
        self.rev = rev
    }

    enum CodingKeys: String, CodingKey {
        case id, type, name, color, lightEntity = "light_entity", order, usage, rev, settings, summary, people
    }

    public var washSettings: WashSettings? { settings.flatMap { try? $0.decode(WashSettings.self) } }
    public var drySettings: DrySettings? { settings.flatMap { try? $0.decode(DrySettings.self) } }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = c.lenient(.type, ZoneType.washBin)
        name = c.lenient(.name, "")
        color = c.lenient(.color, [154, 165, 168])
        lightEntity = c.optional(.lightEntity)
        order = c.lenient(.order, 0)
        usage = c.lenient(.usage, 0)
        rev = c.optional(.rev)
        settings = c.optional(.settings)
        summary = c.optional(.summary)
        people = c.lenient(.people, [])
    }
}

public enum ZoneType {
    public static let washBin = "wash_bin"
    public static let dryType = "dry_type"
    /// v0.3.19: closets travel as zones in the app's cache (`data.closets`).
    public static let closet = "closet"
}

extension Zone {
    /// A closet record as a zone (`type` forced to `closet`).
    public static func asCloset(_ zone: Zone) -> Zone {
        var z = zone
        z.type = ZoneType.closet
        return z
    }
}

public struct UnknownTag: Codable, Sendable, Hashable, Identifiable {
    public var uid: String
    public var firstSeen: String?
    public var lastSeen: String?
    public var station: String?
    public var count: Int
    public var rev: Int?
    public var id: String { uid }

    public init(uid: String, firstSeen: String? = nil, lastSeen: String? = nil, station: String? = nil,
                count: Int = 1, rev: Int? = nil) {
        self.uid = uid
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.station = station
        self.count = count
        self.rev = rev
    }

    enum CodingKeys: String, CodingKey {
        case uid, firstSeen = "first_seen", lastSeen = "last_seen", station, count, rev
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        firstSeen = c.optional(.firstSeen)
        lastSeen = c.optional(.lastSeen)
        station = c.optional(.station)
        count = c.lenient(.count, 1)
        rev = c.optional(.rev)
    }
}

public struct StationHealth: Codable, Sendable, Hashable, Identifiable {
    public var station: String
    public var configured: Bool
    public var online: Bool?
    public var lastTap: String?
    public var id: String { station }

    public init(station: String, configured: Bool, online: Bool?, lastTap: String?) {
        self.station = station
        self.configured = configured
        self.online = online
        self.lastTap = lastTap
    }

    enum CodingKeys: String, CodingKey { case station, configured, online, lastTap = "last_tap" }
}

public struct Person: Codable, Sendable, Hashable, Identifiable {
    public var entityID: String
    public var name: String
    public var id: String { entityID }

    public init(entityID: String, name: String) {
        self.entityID = entityID
        self.name = name
    }

    enum CodingKeys: String, CodingKey { case entityID = "entity_id", name }
}

/// `owners[person]`. v0.3.0 adds fit and the pile reminder, v0.3.1 the schedule.
/// `weight_entity` and `measurements` are deliberately not decoded: body data
/// stays in Home Assistant and never reaches this device's cache.
public struct OwnerSettings: Codable, Sendable, Hashable {
    public var workLabel: String
    public var fitEnabled: Bool
    public var child: Bool
    public var showFitScores: Bool
    /// Home Assistant already sends this person's notifications somewhere (a notify target is set).
    public var hasNotifyTarget: Bool
    public var fitPausedUntil: String?
    public var pileReminder: PileReminder
    public var schedule: DaySchedule?

    public init(workLabel: String = "Work", fitEnabled: Bool = false, child: Bool = false, showFitScores: Bool = false,
                hasNotifyTarget: Bool = false, fitPausedUntil: String? = nil, pileReminder: PileReminder = PileReminder(),
                schedule: DaySchedule? = nil) {
        self.workLabel = workLabel
        self.fitEnabled = fitEnabled
        self.child = child
        self.showFitScores = showFitScores
        self.hasNotifyTarget = hasNotifyTarget
        self.fitPausedUntil = fitPausedUntil
        self.pileReminder = pileReminder
        self.schedule = schedule
    }

    enum CodingKeys: String, CodingKey {
        case workLabel = "work_label", fitEnabled = "fit_enabled", child, showFitScores = "show_fit_scores"
        case notify, hasNotifyTarget = "has_notify_target", fitPausedUntil = "fit_paused_until"
        case pileReminder = "pile_reminder", schedule
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workLabel = c.lenient(.workLabel, "Work")
        fitEnabled = c.lenient(.fitEnabled, false)
        child = c.lenient(.child, false)
        showFitScores = c.lenient(.showFitScores, false)
        // The server sends the target's name; only whether one is set is kept.
        let target: String? = c.optional(.notify)
        hasNotifyTarget = c.optional(.hasNotifyTarget) ?? (target?.isEmpty == false)
        fitPausedUntil = c.optional(.fitPausedUntil)
        pileReminder = c.lenient(.pileReminder, PileReminder())
        schedule = c.optional(.schedule)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(workLabel, forKey: .workLabel)
        try c.encode(fitEnabled, forKey: .fitEnabled)
        try c.encode(child, forKey: .child)
        try c.encode(showFitScores, forKey: .showFitScores)
        try c.encode(hasNotifyTarget, forKey: .hasNotifyTarget)
        try c.encodeIfPresent(fitPausedUntil, forKey: .fitPausedUntil)
        try c.encode(pileReminder, forKey: .pileReminder)
        try c.encodeIfPresent(schedule, forKey: .schedule)
    }

    /// Fit questions are paused (Pause 30 days).
    public func isFitPaused(now: Date = .now) -> Bool {
        guard let until = HADate.parse(fitPausedUntil) else { return false }
        return until > now
    }
}

public struct WardrobeInfo: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var aiEntity: String?
    public var currency: String?
    public var photoLimit: Int

    public init(enabled: Bool = false, aiEntity: String? = nil, currency: String? = nil, photoLimit: Int = 8) {
        self.enabled = enabled
        self.aiEntity = aiEntity
        self.currency = currency
        self.photoLimit = photoLimit
    }

    enum CodingKeys: String, CodingKey {
        case enabled, aiEntity = "ai_entity", currency, photoLimit = "photo_limit"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.lenient(.enabled, false)
        aiEntity = c.optional(.aiEntity)
        currency = c.optional(.currency)
        photoLimit = c.lenient(.photoLimit, 8)
    }
}

// MARK: - Purchases

public struct PurchaseCard: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var status: String
    public var store: String?
    public var storeKey: String?
    public var orderRef: String?
    public var orderDate: String?
    public var currency: String?
    public var name: String
    public var brand: String?
    public var color: String?
    public var size: String?
    public var quantity: Int?
    public var unitPrice: Double?
    public var productURL: String?
    public var photos: [String]
    public var garmentID: String?
    public var created: String?
    public var updated: String?
    public var statusChanged: String?
    public var uniformSupplier: Bool
    public var photoURLs: [PhotoURL]?
    public var rev: Int?
    /// v0.2.5: the fit or cut from the order email ("slim", "tall").
    public var cut: String?
    /// v0.2.6 purchase_assign: the household member this card is for (a person entity).
    public var owner: String?
    /// v0.2.6 purchase_assign: who the server thinks it's for.
    public var suggestedOwner: String?
    /// v0.2.6 purchase_groups: the quantity was set by hand, so new emails don't change it.
    public var quantityLocked: Bool
    /// v0.2.6 purchase_groups: one line per purchase, oldest first.
    public var history: [PurchaseEntry]
    /// v0.2.6: garments matched so far, each with the units it took.
    public var matches: [PurchaseMatch]
    /// v0.2.6: units neither matched nor dismissed (the card stays waiting until 0).
    public var remaining: Int?
    public var dismissedUnits: Int
    /// v0.2.6: the cut mapped to a fit option, and the size line (tall, petite, plus, maternity).
    public var fit: String?
    public var sizeCut: String?
    /// v0.3.2: an earlier try-on of the same item, and this card's own try-on.
    public var triedBefore: TriedBefore?
    public var tryonID: String?
    /// v0.3.16: equal for cards from one order ("Next item in this order").
    public var orderKey: String?
    /// v0.3.16 `purchase_prefill`: the next unit's values from the email, each with its source.
    public var reviewFields: ReviewFields?
    /// v0.3.18 `structured_review`: the pickers' starting values and closet suggestions.
    public var reviewStructured: ReviewStructured?

    public init(
        id: String, status: String = "new", store: String? = nil, storeKey: String? = nil,
        orderRef: String? = nil, orderDate: String? = nil, currency: String? = nil, name: String,
        brand: String? = nil, color: String? = nil, size: String? = nil, quantity: Int? = nil,
        unitPrice: Double? = nil, productURL: String? = nil, photos: [String] = [], garmentID: String? = nil,
        created: String? = nil, updated: String? = nil, statusChanged: String? = nil,
        uniformSupplier: Bool = false, photoURLs: [PhotoURL]? = nil, rev: Int? = nil, cut: String? = nil,
        owner: String? = nil, suggestedOwner: String? = nil, quantityLocked: Bool = false,
        history: [PurchaseEntry] = [], matches: [PurchaseMatch] = [], remaining: Int? = nil,
        dismissedUnits: Int = 0, fit: String? = nil, sizeCut: String? = nil,
        orderKey: String? = nil, reviewFields: ReviewFields? = nil, reviewStructured: ReviewStructured? = nil
    ) {
        self.reviewStructured = reviewStructured
        self.orderKey = orderKey
        self.reviewFields = reviewFields
        self.cut = cut
        self.owner = owner
        self.suggestedOwner = suggestedOwner
        self.quantityLocked = quantityLocked
        self.history = history
        self.matches = matches
        self.remaining = remaining
        self.dismissedUnits = dismissedUnits
        self.fit = fit
        self.sizeCut = sizeCut
        self.id = id
        self.status = status
        self.store = store
        self.storeKey = storeKey
        self.orderRef = orderRef
        self.orderDate = orderDate
        self.currency = currency
        self.name = name
        self.brand = brand
        self.color = color
        self.size = size
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.productURL = productURL
        self.photos = photos
        self.garmentID = garmentID
        self.created = created
        self.updated = updated
        self.statusChanged = statusChanged
        self.uniformSupplier = uniformSupplier
        self.photoURLs = photoURLs
        self.rev = rev
    }

    enum CodingKeys: String, CodingKey {
        case id, status, store, storeKey = "store_key", orderRef = "order_ref", orderDate = "order_date"
        case currency, name, brand, color, size, quantity, unitPrice = "unit_price"
        case productURL = "product_url", photos, garmentID = "garment_id", created, updated
        case statusChanged = "status_changed", uniformSupplier = "uniform_supplier"
        case photoURLs = "photo_urls", rev, cut, owner, suggestedOwner = "suggested_owner"
        case quantityLocked = "quantity_locked", history, matches, remaining
        case dismissedUnits = "dismissed_units", fit, sizeCut = "size_cut"
        case triedBefore = "tried_before", tryonID = "tryon_id"
        case orderKey = "order_key", reviewFields = "review_fields"
        case reviewStructured = "review_structured"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = c.lenient(.status, "new")
        store = c.optional(.store)
        storeKey = c.optional(.storeKey)
        orderRef = c.optional(.orderRef)
        orderDate = c.optional(.orderDate)
        currency = c.optional(.currency)
        name = c.lenient(.name, "")
        brand = c.optional(.brand)
        color = c.optional(.color)
        size = c.optional(.size)
        quantity = c.optional(.quantity)
        unitPrice = c.optional(.unitPrice)
        productURL = c.optional(.productURL)
        photos = c.lenient(.photos, [])
        garmentID = c.optional(.garmentID)
        created = c.optional(.created)
        updated = c.optional(.updated)
        statusChanged = c.optional(.statusChanged)
        uniformSupplier = c.lenient(.uniformSupplier, false)
        photoURLs = c.optional(.photoURLs)
        rev = c.optional(.rev)
        cut = c.optional(.cut)
        owner = c.optional(.owner)
        suggestedOwner = c.optional(.suggestedOwner)
        quantityLocked = c.lenient(.quantityLocked, false)
        history = c.lossy(.history)
        matches = c.lossy(.matches)
        remaining = c.optional(.remaining)
        dismissedUnits = c.lenient(.dismissedUnits, 0)
        fit = c.optional(.fit)
        sizeCut = c.optional(.sizeCut)
        triedBefore = c.optional(.triedBefore)
        tryonID = c.optional(.tryonID)
        orderKey = c.optional(.orderKey)
        reviewFields = c.optional(.reviewFields)
        reviewStructured = c.optional(.reviewStructured)
        // Before v0.2.6 a matched card was one match of all its units.
        if matches.isEmpty, status == "matched", let garmentID { matches = [PurchaseMatch(garmentID: garmentID, units: units)] }
    }

    /// Units in this card (1 unless the order said otherwise).
    public var units: Int { max(1, quantity ?? 1) }
    /// Garments matched so far.
    public var garmentIDs: [String] { matches.map(\.garmentID) }
    public var matchedUnits: Int { matches.reduce(0) { $0 + $1.units } }
    /// Units still waiting for a garment (the server's `remaining` when it sends it).
    public var unmatchedUnits: Int { remaining ?? max(0, units - matchedUnits - dismissedUnits) }

    /// Waiting in the inbox (not matched, dismissed or archived).
    public var isWaiting: Bool { status == "new" || status == "updated" }
    public var isArchived: Bool { status == "dismissed" || status == "archived" || status == "not_clothing" }
}

/// One wear-log entry (v0.2.8): `{id, at, source}`, plus `station` for v0.3's station
/// wears. Unknown sources and keys are kept or ignored, never fatal.
public struct WearEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var at: String?
    /// `manual` ("Wore it"), `station` (v0.3), or anything newer.
    public var source: String
    public var station: String?

    public init(id: String, at: String? = nil, source: String = "manual", station: String? = nil) {
        self.id = id
        self.at = at
        self.source = source
        self.station = station
    }

    enum CodingKeys: String, CodingKey { case id, at, source, station }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = c.optional(.at)
        source = c.lenient(.source, "manual")
        station = c.optional(.station)
    }

    /// Only manual wears can be undone (`garment/wear_undo` → `unknown_wear` otherwise).
    public var isUndoable: Bool { source == "manual" }
}

/// One purchase in a card's history (v0.2.6): `{id, order_ref, order_date, store, unit_price, currency, quantity}`.
public struct PurchaseEntry: Codable, Sendable, Hashable, Identifiable {
    /// The purchase id `purchases/split` takes.
    public var id: String
    public var orderRef: String?
    public var orderDate: String?
    public var store: String?
    public var unitPrice: Double?
    public var currency: String?
    public var quantity: Int?

    public init(id: String = UUID().uuidString, orderRef: String? = nil, orderDate: String? = nil, store: String? = nil,
                unitPrice: Double? = nil, currency: String? = nil, quantity: Int? = nil) {
        self.id = id
        self.orderRef = orderRef
        self.orderDate = orderDate
        self.store = store
        self.unitPrice = unitPrice
        self.currency = currency
        self.quantity = quantity
    }

    enum CodingKeys: String, CodingKey {
        case id, orderRef = "order_ref", orderDate = "order_date", store, unitPrice = "unit_price", currency, quantity
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        orderRef = c.optional(.orderRef)
        orderDate = c.optional(.orderDate)
        store = c.optional(.store)
        unitPrice = c.optional(.unitPrice)
        currency = c.optional(.currency)
        quantity = c.optional(.quantity)
        id = c.optional(.id) ?? [orderRef, orderDate].compactMap { $0 }.joined(separator: "-")
    }
}

/// A garment matched to some of a card's units (v0.2.6).
public struct PurchaseMatch: Codable, Sendable, Hashable {
    public var garmentID: String
    public var units: Int

    public init(garmentID: String, units: Int) {
        self.garmentID = garmentID
        self.units = units
    }

    enum CodingKeys: String, CodingKey { case garmentID = "garment_id", units }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        garmentID = try c.decode(String.self, forKey: .garmentID)
        units = c.lenient(.units, 1)
    }
}

/// An order email that couldn't be read after 3 attempts (v0.2.4).
public struct UnreadableEmail: Codable, Sendable, Hashable {
    public var store: String?
    public var date: String?
    public var senderDomain: String?
    public var error: String?

    public init(store: String? = nil, date: String? = nil, senderDomain: String? = nil, error: String? = nil) {
        self.store = store
        self.date = date
        self.senderDomain = senderDomain
        self.error = error
    }

    enum CodingKeys: String, CodingKey { case store, date, senderDomain = "sender_domain", error }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        store = c.optional(.store)
        date = c.optional(.date)
        senderDomain = c.optional(.senderDomain)
        error = c.optional(.error)
    }
}

public struct UniformOffer: Codable, Sendable, Hashable, Identifiable {
    public var storeKey: String
    public var store: String
    public var count: Int
    public var id: String { storeKey }

    public init(storeKey: String, store: String, count: Int) {
        self.storeKey = storeKey
        self.store = store
        self.count = count
    }

    enum CodingKeys: String, CodingKey { case storeKey = "store_key", store, count }
}

/// `purchases` in the snapshot: status plus cards.
public struct PurchasesInfo: Codable, Sendable, Hashable {
    public var connected: Bool
    public var provider: String?
    public var stores: Int
    public var lastCheck: String?
    public var lastError: String?
    public var newCards: Int
    public var cards: [PurchaseCard]
    public var archived: [PurchaseCard]
    public var uniformOffers: [UniformOffer]
    /// Members only: cards matched to their own garments.
    public var mine: [PurchaseCard]
    /// Members, v0.2.6 purchase_assign: waiting cards assigned to them.
    public var assigned: [PurchaseCard]
    /// v0.2.4: emails skipped after 3 failed reads.
    public var unreadable: [UnreadableEmail]
    /// v0.2.6: the one-time cleanup result `{removed, grouped}` until it's been seen.
    public var cleanup: [String: Int]

    public init(connected: Bool = false, provider: String? = nil, stores: Int = 0, lastCheck: String? = nil,
                lastError: String? = nil, newCards: Int = 0, cards: [PurchaseCard] = [],
                archived: [PurchaseCard] = [], uniformOffers: [UniformOffer] = [], mine: [PurchaseCard] = [],
                assigned: [PurchaseCard] = [], unreadable: [UnreadableEmail] = [], cleanup: [String: Int] = [:]) {
        self.mine = mine
        self.assigned = assigned
        self.unreadable = unreadable
        self.cleanup = cleanup
        self.connected = connected
        self.provider = provider
        self.stores = stores
        self.lastCheck = lastCheck
        self.lastError = lastError
        self.newCards = newCards
        self.cards = cards
        self.archived = archived
        self.uniformOffers = uniformOffers
    }

    enum CodingKeys: String, CodingKey {
        case connected, provider, stores, lastCheck = "last_check", lastError = "last_error"
        case newCards = "new_cards", cards, archived, uniformOffers = "uniform_offers", mine
        case assigned, unreadable, cleanup
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connected = c.lenient(.connected, false)
        provider = c.optional(.provider)
        stores = c.lenient(.stores, 0)
        lastCheck = c.optional(.lastCheck)
        lastError = c.optional(.lastError)
        newCards = c.lenient(.newCards, 0)
        cards = c.lossy(.cards)
        archived = c.lossy(.archived)
        uniformOffers = c.lossy(.uniformOffers)
        mine = c.lossy(.mine)
        assigned = c.lossy(.assigned)
        unreadable = c.lossy(.unreadable)
        cleanup = c.lenient(.cleanup, [:])
    }
}
