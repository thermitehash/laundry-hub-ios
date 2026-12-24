import Foundation

// Laundry Hub v0.3.0–v0.3.4 (docs/app-api.md): outings, fit, suggestions,
// "Still want this?", stats, try-ons and smart add. Every field is optional on
// the wire and decoded leniently, so older servers (no field) and newer ones
// (extra fields) both work. Weight, measurements and raw fit answers are never
// decoded: the server keeps them, and so they never reach this device's cache.

// MARK: - Garment extras

/// `out` while `state` is `wearing` (v0.3.0): when it left, and whether it's on the pile.
public struct OutInfo: Codable, Sendable, Hashable {
    public var since: String?
    /// "Out, could wear again" (a pile station, or the phone's `out` action).
    public var pile: Bool
    public var wearLogged: Bool

    public init(since: String? = nil, pile: Bool = false, wearLogged: Bool = false) {
        self.since = since
        self.pile = pile
        self.wearLogged = wearLogged
    }

    enum CodingKeys: String, CodingKey { case since, pile, wearLogged = "wear_logged" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        since = c.optional(.since)
        pile = c.lenient(.pile, false)
        wearLogged = c.lenient(.wearLogged, false)
    }
}

/// An open fit question (v0.3.0). `text` is the server's neutral wording; show it as is.
public struct FitQuestion: Codable, Sendable, Hashable {
    public var askedAt: String?
    public var kind: String?
    public var reason: String?
    /// `tightness` (5 steps), `details` (optional length and look & feel) or `still_fits` (children).
    public var stage: String
    public var text: String
    public var lengthLabel: String?

    public init(askedAt: String? = nil, kind: String? = nil, reason: String? = nil, stage: String = "tightness",
                text: String, lengthLabel: String? = nil) {
        self.askedAt = askedAt
        self.kind = kind
        self.reason = reason
        self.stage = stage
        self.text = text
        self.lengthLabel = lengthLabel
    }

    enum CodingKeys: String, CodingKey {
        case askedAt = "asked_at", kind, reason, stage, text, lengthLabel = "length_label"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        askedAt = c.optional(.askedAt)
        kind = c.optional(.kind)
        reason = c.optional(.reason)
        stage = c.lenient(.stage, "tightness")
        text = c.lenient(.text, "")
        lengthLabel = c.optional(.lengthLabel)
    }

    public var isStillFits: Bool { stage == "still_fits" }
    public var isDetails: Bool { stage == "details" }
}

/// `fit` (only when that person turned on "Show fit scores").
public struct FitScore: Codable, Sendable, Hashable {
    public var score: Int
    public var confidence: Double

    public init(score: Int, confidence: Double) {
        self.score = score
        self.confidence = confidence
    }

    enum CodingKeys: String, CodingKey { case score, confidence }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        score = c.optional(.score) ?? (c.optional(.score) as Double?).map { Int($0.rounded()) } ?? 0
        confidence = c.lenient(.confidence, 0)
    }
}

/// "Still want this?" (v0.3.1): skipped N times, not worn in N days.
public struct StillWant: Codable, Sendable, Hashable {
    public var askedAt: String?
    public var skips: Int
    public var eligibleDays: Int

    public init(askedAt: String? = nil, skips: Int = 0, eligibleDays: Int = 0) {
        self.askedAt = askedAt
        self.skips = skips
        self.eligibleDays = eligibleDays
    }

    enum CodingKeys: String, CodingKey { case askedAt = "asked_at", skips, eligibleDays = "eligible_days" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        askedAt = c.optional(.askedAt)
        skips = c.lenient(.skips, 0)
        eligibleDays = c.lenient(.eligibleDays, 0)
    }
}

/// A sale listing (v0.3.1). `price` is an estimate.
public struct Listing: Codable, Sendable, Hashable {
    public var title: String
    public var text: String
    public var price: Double?
    public var currency: String?
    /// `ai` or `local`.
    public var method: String?

    public init(title: String, text: String, price: Double? = nil, currency: String? = nil, method: String? = nil) {
        self.title = title
        self.text = text
        self.price = price
        self.currency = currency
        self.method = method
    }

    enum CodingKeys: String, CodingKey { case title, text, price, currency, method }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.lenient(.title, "")
        text = c.lenient(.text, "")
        price = c.optional(.price)
        currency = c.optional(.currency)
        method = c.optional(.method)
    }
}

/// A garment the server matched to a descriptor or product ("You already own…").
public struct OwnedRef: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    /// `styled_owned` only: the store's phrase ("wide-leg trousers").
    public var descriptor: String?

    public init(id: String, name: String, descriptor: String? = nil) {
        self.id = id
        self.name = name
        self.descriptor = descriptor
    }

    enum CodingKeys: String, CodingKey { case id, name, descriptor }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "")
        descriptor = c.optional(.descriptor)
    }
}

/// "From the store page": a related product (v0.3.4). `kind` is `pairs_with` or `similar`.
public struct RelatedItem: Codable, Sendable, Hashable, Identifiable {
    public var name: String
    public var url: String?
    public var image: String?
    public var price: Double?
    public var currency: String?
    public var kind: String
    public var ownedLike: OwnedRef?

    public init(name: String, url: String? = nil, image: String? = nil, price: Double? = nil, currency: String? = nil,
                kind: String = "similar", ownedLike: OwnedRef? = nil) {
        self.name = name
        self.url = url
        self.image = image
        self.price = price
        self.currency = currency
        self.kind = kind
        self.ownedLike = ownedLike
    }

    public var id: String { (url ?? "") + "|" + name }
    /// The panel's chip: "Pairs with" or "Similar".
    public var kindLabel: String { kind == "pairs_with" ? "Pairs with" : "Similar" }

    enum CodingKeys: String, CodingKey { case name, url, image, price, currency, kind, ownedLike = "owned_like" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)  // a product without a name is skipped
        url = c.optional(.url)
        image = c.optional(.image)
        price = c.optional(.price)
        currency = c.optional(.currency)
        kind = c.lenient(.kind, "similar")
        ownedLike = c.optional(.ownedLike)
    }
}

/// An earlier try-on of the same item (v0.3.2): "Tried before: size M, returned (too small)".
public struct TriedBefore: Codable, Sendable, Hashable {
    public var tryonID: String?
    public var at: String?
    public var size: String?
    public var outcome: String
    public var reasons: [String]

    public init(tryonID: String? = nil, at: String? = nil, size: String? = nil, outcome: String, reasons: [String] = []) {
        self.tryonID = tryonID
        self.at = at
        self.size = size
        self.outcome = outcome
        self.reasons = reasons
    }

    enum CodingKeys: String, CodingKey { case tryonID = "tryon_id", at, size, outcome, reasons }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tryonID = c.optional(.tryonID)
        at = c.optional(.at)
        size = c.optional(.size)
        outcome = c.lenient(.outcome, "")
        reasons = c.lenient(.reasons, [])
    }

    /// lib.js `triedText`.
    public var text: String {
        let reasonText = reasons.map { TryOn.reasonLabel($0) }.joined(separator: ", ")
        var out = "Tried before"
        if let size, !size.isEmpty { out += ": size \(size)" }
        out += ", \(TryOn.outcomeLabel(outcome).lowercased())"
        if !reasonText.isEmpty { out += " (\(reasonText.lowercased()))" }
        return out
    }
}

/// A garment's own try-on (`tryon`: `{id, outcome, reasons}`).
public struct TryonRef: Codable, Sendable, Hashable {
    public var id: String
    public var outcome: String
    public var reasons: [String]

    public init(id: String, outcome: String, reasons: [String] = []) {
        self.id = id
        self.outcome = outcome
        self.reasons = reasons
    }

    enum CodingKeys: String, CodingKey { case id, outcome, reasons }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        outcome = c.lenient(.outcome, "")
        reasons = c.lenient(.reasons, [])
    }
}

/// Every v0.3 garment field. Kept as one value so the long-standing `Garment`
/// initialiser stays untouched; decoded from the same (flat) JSON object.
public struct GarmentV3: Codable, Sendable, Hashable {
    public var out: OutInfo?
    public var washCount: Int
    public var costPerWear: Double?
    public var fitQuestion: FitQuestion?
    public var fitHints: [String]
    public var retireSuggested: Bool
    public var lengthLabel: String?
    public var fit: FitScore?
    public var skipCount: Int
    public var lastSuggested: String?
    public var stillWant: StillWant?
    public var listing: Listing?
    public var salePrice: Double?
    public var lifecycleChanged: String?
    public var care: String?
    public var stylingNotes: String?
    public var styledWith: [String]
    public var relatedItems: [RelatedItem]
    public var styledOwned: [OwnedRef]
    public var tryon: TryonRef?
    public var triedBefore: TriedBefore?
    /// v0.3.5: on drafts only.
    public var draft: DraftInfo?
    /// v0.3.7: "confirmed" (also every garment from before 0.3.7) or "to_confirm".
    public var careStatus: String = "confirmed"
    public var careSuggestion: CareSuggestion?
    /// v0.3.8: wash bin and dry type confirmed one at a time.
    public var careConfirmed: CareConfirmed?
    /// v0.3.15: the server's flow step (`standby`/`bin`/`drying`/`closet`/`untracked`, nil when
    /// archived) and whether it's clean at the laundry. The app maps state itself (`Garment.flowStep`,
    /// same rules as flow.py) so offline edits move it at once; these are what the server said.
    public var flow: String?
    public var toPutAway: Bool?
    /// 0.3.29 `garment_structured`: the values the review's pickers open with on the garment page.
    public var structured: StructuredValues?
    /// 0.3.18 review details (care symbols shown near the top of the garment page).
    public var labelDetails: GarmentLabelDetails?

    public init(
        out: OutInfo? = nil, washCount: Int = 0, costPerWear: Double? = nil, fitQuestion: FitQuestion? = nil,
        fitHints: [String] = [], retireSuggested: Bool = false, lengthLabel: String? = nil, fit: FitScore? = nil,
        skipCount: Int = 0, lastSuggested: String? = nil, stillWant: StillWant? = nil, listing: Listing? = nil,
        salePrice: Double? = nil, lifecycleChanged: String? = nil, care: String? = nil, stylingNotes: String? = nil,
        styledWith: [String] = [], relatedItems: [RelatedItem] = [], styledOwned: [OwnedRef] = [],
        tryon: TryonRef? = nil, triedBefore: TriedBefore? = nil
    ) {
        self.out = out
        self.washCount = washCount
        self.costPerWear = costPerWear
        self.fitQuestion = fitQuestion
        self.fitHints = fitHints
        self.retireSuggested = retireSuggested
        self.lengthLabel = lengthLabel
        self.fit = fit
        self.skipCount = skipCount
        self.lastSuggested = lastSuggested
        self.stillWant = stillWant
        self.listing = listing
        self.salePrice = salePrice
        self.lifecycleChanged = lifecycleChanged
        self.care = care
        self.stylingNotes = stylingNotes
        self.styledWith = styledWith
        self.relatedItems = relatedItems
        self.styledOwned = styledOwned
        self.tryon = tryon
        self.triedBefore = triedBefore
    }

    enum CodingKeys: String, CodingKey {
        case out, washCount = "wash_count", costPerWear = "cost_per_wear", fitQuestion = "fit_question"
        case fitHints = "fit_hints", retireSuggested = "retire_suggested", lengthLabel = "length_label", fit
        case skipCount = "skip_count", lastSuggested = "last_suggested", stillWant = "still_want", listing
        case salePrice = "sale_price", lifecycleChanged = "lifecycle_changed", care, stylingNotes = "styling_notes"
        case styledWith = "styled_with", relatedItems = "related_items", styledOwned = "styled_owned", tryon
        case triedBefore = "tried_before", draft
        case careStatus = "care_status", careSuggestion = "care_suggestion", careConfirmed = "care_confirmed"
        case flow, toPutAway = "to_put_away"
        case structured, labelDetails = "details"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        out = c.optional(.out)
        washCount = c.lenient(.washCount, 0)
        costPerWear = c.optional(.costPerWear)
        fitQuestion = c.optional(.fitQuestion)
        fitHints = c.lenient(.fitHints, [])
        retireSuggested = c.lenient(.retireSuggested, false)
        lengthLabel = c.optional(.lengthLabel)
        fit = c.optional(.fit)
        skipCount = c.lenient(.skipCount, 0)
        lastSuggested = c.optional(.lastSuggested)
        stillWant = c.optional(.stillWant)
        listing = c.optional(.listing)
        salePrice = c.optional(.salePrice)
        lifecycleChanged = c.optional(.lifecycleChanged)
        care = c.optional(.care)
        stylingNotes = c.optional(.stylingNotes)
        styledWith = c.lenient(.styledWith, [])
        relatedItems = c.lossy(.relatedItems)
        styledOwned = c.lossy(.styledOwned)
        tryon = c.optional(.tryon)
        triedBefore = c.optional(.triedBefore)
        draft = c.optional(.draft)
        careStatus = c.lenient(.careStatus, "confirmed")
        careSuggestion = c.optional(.careSuggestion)
        careConfirmed = c.optional(.careConfirmed)
        flow = c.optional(.flow)
        toPutAway = c.optional(.toPutAway)
        structured = c.optional(.structured)
        labelDetails = c.optional(.labelDetails)
    }

    public var careToConfirm: Bool { careStatus == "to_confirm" }

    /// Which care fields are confirmed: 0.3.8's `care_confirmed`, else both or neither by status.
    public var careDone: CareConfirmed {
        guard careToConfirm else { return CareConfirmed() }
        return careConfirmed ?? .none
    }
}

/// The part of a garment's `details` the garment page shows (0.3.18).
public struct GarmentLabelDetails: Codable, Sendable, Hashable {
    public var careSymbols: [String] = []

    public init(careSymbols: [String] = []) { self.careSymbols = careSymbols }

    enum CodingKeys: String, CodingKey { case careSymbols = "care_symbols" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        careSymbols = c.lenient(.careSymbols, [])
    }
}

/// `lifecycle` values (v0.3.1 `garment/lifecycle`, v0.3.2 `returned`, v0.3.4 `draft`).
public enum Lifecycle: String, Sendable, CaseIterable, Identifiable {
    case active, stored, forSale = "for_sale", sold, donated, returned
    public var id: String { rawValue }

    /// detail.js `LIFE`.
    public var label: String {
        switch self {
        case .active: "Active"
        case .stored: "Stored"
        case .forSale: "For sale"
        case .sold: "Sold"
        case .donated: "Donated"
        case .returned: "Returned"
        }
    }

    /// `garment/lifecycle` accepts these (returned goes through `garment/returned`).
    public static let settable: [Lifecycle] = [.active, .stored, .forSale, .sold, .donated]
    /// The Closet's Archived filter.
    public static let archived: [Lifecycle] = [.donated, .sold, .forSale, .returned]
    public static let draft = "draft"
    /// Sold, donated and returned free the garment's tags.
    public var freesTags: Bool { self == .sold || self == .donated || self == .returned }
}

// MARK: - Suggestions (v0.3.1)

/// v0.3.5: the forecast for the hours the person is out (high, low, the highest
/// chance of rain, the strongest wind), or the current reading (`source`).
public struct Weather: Codable, Sendable, Hashable {
    public var temperatureC: Double?
    public var condition: String?
    public var warmth: Int?
    public var rain: Bool
    public var highC: Double?
    public var lowC: Double?
    public var precipChance: Int?
    public var windKmh: Double?
    /// An outer layer is worth it.
    public var layer: Bool
    /// `forecast` or `current`.
    public var source: String?
    /// The hours used, `[start, end]` (ISO).
    public var window: [String]?

    public init(temperatureC: Double? = nil, condition: String? = nil, warmth: Int? = nil, rain: Bool = false,
                highC: Double? = nil, lowC: Double? = nil, precipChance: Int? = nil, windKmh: Double? = nil,
                layer: Bool = false, source: String? = nil, window: [String]? = nil) {
        self.temperatureC = temperatureC
        self.condition = condition
        self.warmth = warmth
        self.rain = rain
        self.highC = highC
        self.lowC = lowC
        self.precipChance = precipChance
        self.windKmh = windKmh
        self.layer = layer
        self.source = source
        self.window = window
    }

    enum CodingKeys: String, CodingKey {
        case temperatureC = "temperature_c", condition, warmth, rain, highC = "high_c", lowC = "low_c"
        case precipChance = "precip_chance", windKmh = "wind_kmh", layer, source, window
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        temperatureC = c.optional(.temperatureC)
        condition = c.optional(.condition)
        warmth = c.optional(.warmth) ?? (c.optional(.warmth) as Double?).map { Int($0) }
        rain = c.lenient(.rain, false)
        highC = c.optional(.highC)
        lowC = c.optional(.lowC)
        precipChance = c.optional(.precipChance) ?? (c.optional(.precipChance) as Double?).map { Int($0.rounded()) }
        windKmh = c.optional(.windKmh)
        layer = c.lenient(.layer, false)
        source = c.optional(.source)
        window = c.optional(.window)
    }

    /// "High 52° · low 39° · 60% rain · bring a layer", in Home Assistant's units.
    public func details(in units: WeatherUnits) -> String {
        var parts: [String] = []
        if let highC { parts.append("High \(units.degrees(highC))°") }
        if let lowC { parts.append("low \(units.degrees(lowC))°") }
        if let precipChance, precipChance > 0 { parts.append("\(precipChance)% rain") }
        if let windKmh, windKmh >= 25 { parts.append("wind \(units.wind(windKmh))") }
        if layer { parts.append("bring a layer") }
        if parts.isEmpty, let condition { parts.append(condition.replacingOccurrences(of: "-", with: " ").capitalized) }
        return parts.joined(separator: " · ")
    }
}

/// `data.units` (v0.3.30): the units Home Assistant shows weather in. The server
/// keeps weather in °C and km/h, so these only change what's shown.
public struct WeatherUnits: Codable, Sendable, Hashable {
    /// `°F` or `°C`.
    public var temperature: String
    /// `mph` or `km/h`.
    public var windSpeed: String

    /// What servers before 0.3.30 mean: no units sent.
    public static let metric = WeatherUnits(temperature: "°C", windSpeed: "km/h")
    public static let us = WeatherUnits(temperature: "°F", windSpeed: "mph")

    public init(temperature: String, windSpeed: String) {
        self.temperature = temperature
        self.windSpeed = windSpeed
    }

    enum CodingKeys: String, CodingKey { case temperature, windSpeed = "wind_speed" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        temperature = c.lenient(.temperature, Self.metric.temperature)
        windSpeed = c.lenient(.windSpeed, Self.metric.windSpeed)
    }

    private var isFahrenheit: Bool { temperature == Self.us.temperature }

    /// A stored °C value as a whole number of degrees.
    public func degrees(_ celsius: Double) -> Int {
        Int((isFahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded())
    }

    /// "48°F".
    public func temperature(_ celsius: Double) -> String { "\(degrees(celsius))\(isFahrenheit ? "°F" : "°C")" }

    /// A stored km/h value: "19 mph".
    public func wind(_ kmh: Double) -> String {
        windSpeed == Self.us.windSpeed ? "\(Int((kmh / 1.609344).rounded())) mph" : "\(Int(kmh.rounded())) km/h"
    }
}

public struct Outfit: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var garmentIDs: [String]
    public var source: String?
    public var wildcard: Bool
    public var note: String?
    public var score: Double?
    /// v0.3.4: follows the store's styling ("Styled like the store photos").
    public var styled: Bool
    /// `wear` or `skip` once answered.
    public var response: String?

    public init(id: String, garmentIDs: [String], source: String? = nil, wildcard: Bool = false, note: String? = nil,
                score: Double? = nil, styled: Bool = false, response: String? = nil) {
        self.id = id
        self.garmentIDs = garmentIDs
        self.source = source
        self.wildcard = wildcard
        self.note = note
        self.score = score
        self.styled = styled
        self.response = response
    }

    enum CodingKeys: String, CodingKey {
        case id, garmentIDs = "garment_ids", source, wildcard, note, score, styled, response
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        garmentIDs = c.lenient(.garmentIDs, [])
        source = c.optional(.source)
        wildcard = c.lenient(.wildcard, false)
        note = c.optional(.note)
        score = c.optional(.score)
        styled = c.lenient(.styled, false)
        response = c.optional(.response)
    }
}

/// `suggest/get` and `data.suggestions[owner]`.
public struct Suggestion: Codable, Sendable, Hashable {
    public var owner: String?
    public var date: String?
    public var dayType: String?
    public var context: String?
    public var weather: Weather?
    public var anchor: String?
    public var outfits: [Outfit]
    public var generatedAt: String?
    /// v0.3.6: the hours the forecast covers ("Shift 07:00–19:00 shift length", "Day 07:05–21:00", "Next 12 hours").
    public var windowLabel: String?
    /// v0.3.5: why the server remade it (midnight, day type, forecast).
    public var refreshedBecause: String?

    public init(owner: String? = nil, date: String? = nil, dayType: String? = nil, context: String? = nil,
                weather: Weather? = nil, anchor: String? = nil, outfits: [Outfit] = [], generatedAt: String? = nil,
                windowLabel: String? = nil, refreshedBecause: String? = nil) {
        self.windowLabel = windowLabel
        self.refreshedBecause = refreshedBecause
        self.owner = owner
        self.date = date
        self.dayType = dayType
        self.context = context
        self.weather = weather
        self.anchor = anchor
        self.outfits = outfits
        self.generatedAt = generatedAt
    }

    enum CodingKeys: String, CodingKey {
        case owner, date, dayType = "day_type", context, weather, anchor, outfits, generatedAt = "generated_at"
        case windowLabel = "window_label", refreshedBecause = "refreshed_because"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owner = c.optional(.owner)
        date = c.optional(.date)
        dayType = c.optional(.dayType)
        context = c.optional(.context)
        weather = c.optional(.weather)
        anchor = c.optional(.anchor)
        outfits = c.lossy(.outfits)
        generatedAt = c.optional(.generatedAt)
        windowLabel = c.optional(.windowLabel)
        refreshedBecause = c.optional(.refreshedBecause)
    }

    /// "Forecast for Shift 07:00–19:00" (the shift, the day, or the next 12 hours).
    public var windowText: String? {
        if weather?.source == "current" { return "Weather now" }
        guard let label = windowLabel ?? (weather?.source == "forecast" ? "Next 12 hours" : nil) else { return nil }
        return "Forecast: \(label)"
    }

    /// home.js `DAY_LABEL`.
    public static func dayLabel(_ type: String?) -> String {
        switch type {
        case "work": "Work day"
        case "off": "Day off"
        case "uniform": "Uniform day"
        case "away": "Away"
        case let other?: other.capitalized
        case nil: "Today"
        }
    }

    /// "Work day · 48°F, rain", in Home Assistant's units.
    public func headline(in units: WeatherUnits) -> String {
        var out = Self.dayLabel(dayType)
        if let t = weather?.temperatureC {
            out += " · \(units.temperature(t))"
            if weather?.rain == true { out += ", rain" }
        }
        return out
    }
}

// MARK: - Wearing today (v0.3.28)

/// `data.wearing[owner]` and `wearing/set`: what a person has on, main pieces first.
public struct WearingToday: Codable, Sendable, Hashable {
    /// The most garments one pick takes (`wearing/set`).
    public static let maxGarments = 20

    public var garmentIDs: [String]
    public var setAt: String?

    public init(garmentIDs: [String], setAt: String? = nil) {
        self.garmentIDs = garmentIDs
        self.setAt = setAt
    }

    enum CodingKeys: String, CodingKey { case garmentIDs = "garment_ids", setAt = "set_at" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        garmentIDs = c.lenient(.garmentIDs, [])
        setAt = c.optional(.setAt)
    }
}

// MARK: - Stats (v0.3.1)

public struct WardrobeStats: Codable, Sendable, Hashable {
    public var garments: Int
    public var worn90d: Int
    public var unworn90d: Int
    public var worn90dPct: Int?
    public var unwornIDs: [String]
    public var mostWorn: [String]
    public var bestCostPerWear: [String]

    public init(garments: Int = 0, worn90d: Int = 0, unworn90d: Int = 0, worn90dPct: Int? = nil,
                unwornIDs: [String] = [], mostWorn: [String] = [], bestCostPerWear: [String] = []) {
        self.garments = garments
        self.worn90d = worn90d
        self.unworn90d = unworn90d
        self.worn90dPct = worn90dPct
        self.unwornIDs = unwornIDs
        self.mostWorn = mostWorn
        self.bestCostPerWear = bestCostPerWear
    }

    enum CodingKeys: String, CodingKey {
        case garments, worn90d = "worn_90d", unworn90d = "unworn_90d", worn90dPct = "worn_90d_pct"
        case unwornIDs = "unworn_ids", mostWorn = "most_worn", bestCostPerWear = "best_cost_per_wear"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        garments = c.lenient(.garments, 0)
        worn90d = c.lenient(.worn90d, 0)
        unworn90d = c.lenient(.unworn90d, 0)
        worn90dPct = c.optional(.worn90dPct) ?? (c.optional(.worn90dPct) as Double?).map { Int($0.rounded()) }
        unwornIDs = c.lenient(.unwornIDs, [])
        mostWorn = c.lenient(.mostWorn, [])
        bestCostPerWear = c.lenient(.bestCostPerWear, [])
    }
}

// MARK: - Try-ons (v0.3.2)

public struct Refund: Codable, Sendable, Hashable {
    public var amount: Double?
    public var currency: String?
    public var at: String?

    public init(amount: Double? = nil, currency: String? = nil, at: String? = nil) {
        self.amount = amount
        self.currency = currency
        self.at = at
    }
}

public struct TryOn: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var owner: String?
    public var at: String?
    /// `card`, `garment` or `in_store`.
    public var source: String?
    public var cardID: String?
    public var garmentID: String?
    public var store: String?
    public var storeKey: String?
    public var orderRef: String?
    public var name: String?
    public var brand: String?
    public var size: String?
    public var price: Double?
    public var currency: String?
    public var productURL: String?
    /// `returning`, `returned`, `refunded`, `kept`, `not_bought`.
    public var outcome: String
    public var reasons: [String]
    public var note: String?
    public var returnedAt: String?
    public var refund: Refund?
    public var remindedAt: String?

    public init(id: String, owner: String? = nil, at: String? = nil, source: String? = nil, cardID: String? = nil,
                garmentID: String? = nil, store: String? = nil, storeKey: String? = nil, orderRef: String? = nil,
                name: String? = nil, brand: String? = nil, size: String? = nil, price: Double? = nil,
                currency: String? = nil, productURL: String? = nil, outcome: String = "returning",
                reasons: [String] = [], note: String? = nil, returnedAt: String? = nil, refund: Refund? = nil,
                remindedAt: String? = nil) {
        self.id = id
        self.owner = owner
        self.at = at
        self.source = source
        self.cardID = cardID
        self.garmentID = garmentID
        self.store = store
        self.storeKey = storeKey
        self.orderRef = orderRef
        self.name = name
        self.brand = brand
        self.size = size
        self.price = price
        self.currency = currency
        self.productURL = productURL
        self.outcome = outcome
        self.reasons = reasons
        self.note = note
        self.returnedAt = returnedAt
        self.refund = refund
        self.remindedAt = remindedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, owner, at, source, cardID = "card_id", garmentID = "garment_id", store, storeKey = "store_key"
        case orderRef = "order_ref", name, brand, size, price, currency, productURL = "product_url", outcome
        case reasons, note, returnedAt = "returned_at", refund, remindedAt = "reminded_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        owner = c.optional(.owner)
        at = c.optional(.at)
        source = c.optional(.source)
        cardID = c.optional(.cardID)
        garmentID = c.optional(.garmentID)
        store = c.optional(.store)
        storeKey = c.optional(.storeKey)
        orderRef = c.optional(.orderRef)
        name = c.optional(.name)
        brand = c.optional(.brand)
        size = c.optional(.size)
        price = c.optional(.price)
        currency = c.optional(.currency)
        productURL = c.optional(.productURL)
        outcome = c.lenient(.outcome, "returning")
        reasons = c.lenient(.reasons, [])
        note = c.optional(.note)
        returnedAt = c.optional(.returnedAt)
        refund = c.optional(.refund)
        remindedAt = c.optional(.remindedAt)
    }

    /// Server reasons, in the panel's order.
    public static let reasons = ["too_small", "too_big", "too_short", "too_long", "fit", "quality", "colour",
                                 "not_as_pictured", "changed_mind", "other"]
    /// The fit-related reasons (the in-store add's "Fit" row).
    public static let fitReasons = ["too_small", "too_big", "too_short", "too_long", "fit"]

    /// lib.js `REASON_LABEL`.
    public static func reasonLabel(_ reason: String) -> String {
        switch reason {
        case "too_small": "Too small"
        case "too_big": "Too big"
        case "too_short": "Too short"
        case "too_long": "Too long"
        case "fit": "Didn't fit right"
        case "quality": "Quality"
        case "colour": "Colour"
        case "not_as_pictured": "Not as pictured"
        case "changed_mind": "Changed my mind"
        case "other": "Other"
        default: reason.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// lib.js `OUTCOME_LABEL`.
    public static func outcomeLabel(_ outcome: String) -> String {
        switch outcome {
        case "returning": "Returning"
        case "returned": "Returned"
        case "refunded": "Refunded"
        case "kept": "Kept"
        case "not_bought": "Left in store"
        default: outcome.capitalized
        }
    }

    /// Returned or returning for 14+ days without a refund (the reminder).
    public func isOverdue(now: Date = .now) -> Bool {
        guard outcome == "returning" || outcome == "returned", let at = HADate.parse(at) else { return false }
        return now.timeIntervalSince(at) >= 14 * 86_400
    }
}

public struct SizeNote: Codable, Sendable, Hashable {
    public var size: String?
    public var outcome: String
    public var reasons: [String]
    public var name: String?

    public init(size: String? = nil, outcome: String, reasons: [String] = [], name: String? = nil) {
        self.size = size
        self.outcome = outcome
        self.reasons = reasons
        self.name = name
    }

    enum CodingKeys: String, CodingKey { case size, outcome, reasons, name }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = c.optional(.size)
        outcome = c.lenient(.outcome, "")
        reasons = c.lenient(.reasons, [])
        name = c.optional(.name)
    }

    /// "M: returning (too small)".
    public var text: String {
        var out = "\(size ?? "?"): \(TryOn.outcomeLabel(outcome).lowercased())"
        if !reasons.isEmpty { out += " (\(reasons.map { TryOn.reasonLabel($0).lowercased() }.joined(separator: ", ")))" }
        return out
    }
}

/// `tryon/list` and `data.tryons[owner]`.
public struct TryonSummary: Codable, Sendable, Hashable {
    public var items: [TryOn]
    public var triedInStore: [TryOn]
    public var count: Int
    public var waitingRefund: Double
    public var refunded: Double
    public var overdue: Int
    public var sizeNotes: [String: [SizeNote]]

    public init(items: [TryOn] = [], triedInStore: [TryOn] = [], count: Int = 0, waitingRefund: Double = 0,
                refunded: Double = 0, overdue: Int = 0, sizeNotes: [String: [SizeNote]] = [:]) {
        self.items = items
        self.triedInStore = triedInStore
        self.count = count
        self.waitingRefund = waitingRefund
        self.refunded = refunded
        self.overdue = overdue
        self.sizeNotes = sizeNotes
    }

    enum CodingKeys: String, CodingKey {
        case items, triedInStore = "tried_in_store", count, waitingRefund = "waiting_refund", refunded, overdue
        case sizeNotes = "size_notes"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lossy(.items)
        triedInStore = c.lossy(.triedInStore)
        count = c.lenient(.count, items.count)
        waitingRefund = c.lenient(.waitingRefund, 0)
        refunded = c.lenient(.refunded, 0)
        overdue = c.lenient(.overdue, 0)
        sizeNotes = c.lenient(.sizeNotes, [:])
    }

    /// Size notes for a brand, matched without case.
    public func notes(forBrand brand: String?) -> [SizeNote] {
        guard let brand = brand?.trimmingCharacters(in: .whitespaces), !brand.isEmpty else { return [] }
        return sizeNotes.first { $0.key.caseInsensitiveCompare(brand) == .orderedSame }?.value ?? []
    }
}

/// `tryon/read_label` (the AI reads a label or price tag; the photo isn't kept).
public struct LabelRead: Codable, Sendable, Hashable {
    public var brand: String?
    public var name: String?
    public var size: String?
    public var price: Double?
    public var material: String?
    public var care: String?
    public var triedBefore: TriedBefore?
    public var sizeNotes: [SizeNote]

    public init(brand: String? = nil, name: String? = nil, size: String? = nil, price: Double? = nil,
                material: String? = nil, care: String? = nil, triedBefore: TriedBefore? = nil, sizeNotes: [SizeNote] = []) {
        self.brand = brand
        self.name = name
        self.size = size
        self.price = price
        self.material = material
        self.care = care
        self.triedBefore = triedBefore
        self.sizeNotes = sizeNotes
    }

    enum CodingKeys: String, CodingKey {
        case brand, name, size, price, material, care, triedBefore = "tried_before", sizeNotes = "size_notes"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brand = c.optional(.brand)
        name = c.optional(.name)
        size = c.optional(.size)
        price = c.optional(.price)
        material = c.optional(.material) ?? (c.optional(.material) as [String]?)?.joined(separator: ", ")
        care = c.optional(.care)
        triedBefore = c.optional(.triedBefore)
        sizeNotes = c.lossy(.sizeNotes)
    }
}

// MARK: - Smart add (v0.3.4)

public struct Duplicates: Codable, Sendable, Hashable {
    public var count: Int
    public var text: String
    public var garmentIDs: [String]

    public init(count: Int, text: String, garmentIDs: [String] = []) {
        self.count = count
        self.text = text
        self.garmentIDs = garmentIDs
    }

    enum CodingKeys: String, CodingKey { case count, text, garmentIDs = "garment_ids" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lenient(.count, 0)
        text = c.lenient(.text, "")
        garmentIDs = c.lenient(.garmentIDs, [])
    }
}

/// `import/preview`, `import/screenshot`, `garment/from_photos`. Kept for 30
/// minutes; nothing is saved until `import/save`.
public struct SmartPreview: Codable, Sendable, Hashable {
    public var token: String
    /// `store_data`, `ai_text`, `ai_screenshot` or `ai_photo`.
    public var method: String?
    /// "Read from store data": shown as is.
    public var methodLabel: String?
    public var name: String?
    public var brand: String?
    public var size: GarmentSize?
    public var sizes: [String]
    public var sizeNeeded: Bool
    public var purchase: PurchaseInfo?
    public var colors: [NamedColor]
    public var material: [String]
    public var care: String?
    public var stylingNotes: String?
    public var styledWith: [String]
    public var relatedItems: [RelatedItem]
    public var duplicates: Duplicates?
    public var owner: String?
    public var images: [String]
    public var type: String?
    public var subtype: String?
    public var triedBefore: TriedBefore?

    public init(token: String, method: String? = nil, methodLabel: String? = nil, name: String? = nil,
                brand: String? = nil, size: GarmentSize? = nil, sizes: [String] = [], sizeNeeded: Bool = false,
                purchase: PurchaseInfo? = nil, colors: [NamedColor] = [], material: [String] = [], care: String? = nil,
                stylingNotes: String? = nil, styledWith: [String] = [], relatedItems: [RelatedItem] = [],
                duplicates: Duplicates? = nil, owner: String? = nil, images: [String] = [], type: String? = nil,
                subtype: String? = nil, triedBefore: TriedBefore? = nil) {
        self.token = token
        self.method = method
        self.methodLabel = methodLabel
        self.name = name
        self.brand = brand
        self.size = size
        self.sizes = sizes
        self.sizeNeeded = sizeNeeded
        self.purchase = purchase
        self.colors = colors
        self.material = material
        self.care = care
        self.stylingNotes = stylingNotes
        self.styledWith = styledWith
        self.relatedItems = relatedItems
        self.duplicates = duplicates
        self.owner = owner
        self.images = images
        self.type = type
        self.subtype = subtype
        self.triedBefore = triedBefore
    }

    enum CodingKeys: String, CodingKey {
        case token, method, methodLabel = "method_label", name, brand, size, sizes, sizeNeeded = "size_needed"
        case purchase, colors, material, care, stylingNotes = "styling_notes", styledWith = "styled_with"
        case relatedItems = "related_items", duplicates, owner, images, type, subtype, triedBefore = "tried_before"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = try c.decode(String.self, forKey: .token)
        method = c.optional(.method)
        methodLabel = c.optional(.methodLabel)
        name = c.optional(.name)
        brand = c.optional(.brand)
        size = c.optional(.size) ?? (c.optional(.size) as String?).map { GarmentSize(label: $0) }
        sizes = c.lenient(.sizes, [])
        sizeNeeded = c.lenient(.sizeNeeded, false)
        purchase = c.optional(.purchase)
        colors = c.lossy(.colors)
        material = c.optional(.material) ?? (c.optional(.material) as String?).map { [$0] } ?? []
        care = c.optional(.care)
        stylingNotes = c.optional(.stylingNotes)
        styledWith = c.lenient(.styledWith, [])
        relatedItems = c.lossy(.relatedItems)
        duplicates = c.optional(.duplicates)
        owner = c.optional(.owner)
        images = c.lenient(.images, [])
        type = c.optional(.type)
        subtype = c.optional(.subtype)
        triedBefore = c.optional(.triedBefore)
    }

    /// The method in words when the server sends no label.
    public var methodText: String {
        if let methodLabel, !methodLabel.isEmpty { return methodLabel }
        switch method {
        case "store_data": return "Read from store data"
        case "ai_text": return "Read by AI from the page"
        case "ai_screenshot": return "Read by AI from the screenshot"
        case "ai_photo": return "Read by AI from the photos"
        default: return "Read from the link"
        }
    }
}

/// What the user changed in a preview: `import/save`'s `edits`.
public struct SmartEdits: Sendable, Hashable {
    public var name: String
    public var brand: String
    public var size: String
    public var color: String
    public var material: String
    public var care: String
    public var store: String
    public var price: String

    public init(_ preview: SmartPreview) {
        name = preview.name ?? ""
        brand = preview.brand ?? ""
        size = preview.size?.label ?? ""
        color = preview.colors.map(\.name).joined(separator: ", ")
        material = preview.material.joined(separator: ", ")
        care = preview.care ?? ""
        store = preview.purchase?.store ?? ""
        price = preview.purchase?.price.map { String(format: "%.2f", $0) } ?? ""
    }

    /// Only the fields that differ from the preview (the server keeps the rest as read).
    public func changes(from preview: SmartPreview) -> [String: JSONValue] {
        let original = SmartEdits(preview)
        var out: [String: JSONValue] = [:]
        func put(_ key: String, _ new: String, _ old: String) {
            let value = new.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value != old.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            out[key] = value.isEmpty ? .null : .string(value)
        }
        put("name", name, original.name)
        put("brand", brand, original.brand)
        put("size", size, original.size)
        put("color", color, original.color)
        put("material", material, original.material)
        put("care", care, original.care)
        put("store", store, original.store)
        let newPrice = price.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if newPrice != original.price {
            out["price"] = newPrice.isEmpty ? .null : Double(newPrice).map { .number($0) } ?? .null
        }
        return out
    }
}

// MARK: - Per-person settings (v0.3.0)

/// `pile_reminder`: `{enabled, time: "HH:MM"}`.
public struct PileReminder: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var time: String

    public init(enabled: Bool = false, time: String = "20:00") {
        self.enabled = enabled
        self.time = time
    }

    enum CodingKeys: String, CodingKey { case enabled, time }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.lenient(.enabled, false)
        time = c.lenient(.time, "20:00")
    }

    /// (hour, minute) of `time`.
    public var hourMinute: (Int, Int) { DaySchedule.parseTime(time) ?? (20, 0) }
}

/// `schedule` (v0.3.1): only what the app needs to time the morning push.
public struct DaySchedule: Codable, Sendable, Hashable {
    public var source: String?
    public var shiftStart: String?
    /// `off`, `morning` or `before_shift`.
    public var deliver: String
    public var morning: String
    public var week: [String: String]
    /// v0.3.5: how long a work day keeps you out; v0.3.6: when a day off's "out" window ends.
    public var shiftHours: Double?
    public var evening: String?
    /// The calendar entity that decides the day (`source` "calendar").
    public var calendar: String?
    /// Repeats instead of the week ("24 on, 48 off").
    public var rotation: Rotation?
    /// A calendar's (or a usual) work day is a uniform day.
    public var uniform: Bool
    /// Single changed days: `2026-12-24` → day type. They beat every source.
    public var overrides: [String: String]

    public struct Rotation: Codable, Sendable, Hashable {
        /// The day the pattern starts, `yyyy-MM-dd`.
        public var anchor: String
        public var pattern: [String]

        public init(anchor: String, pattern: [String]) {
            self.anchor = anchor
            self.pattern = pattern
        }
    }

    public init(source: String? = nil, shiftStart: String? = nil, deliver: String = "off", morning: String = "07:00",
                week: [String: String] = [:], shiftHours: Double? = nil, evening: String? = nil, calendar: String? = nil,
                rotation: Rotation? = nil, uniform: Bool = false, overrides: [String: String] = [:]) {
        self.calendar = calendar
        self.rotation = rotation
        self.uniform = uniform
        self.overrides = overrides
        self.shiftHours = shiftHours
        self.evening = evening
        self.source = source
        self.shiftStart = shiftStart
        self.deliver = deliver
        self.morning = morning
        self.week = week
    }

    enum CodingKeys: String, CodingKey {
        case source, shiftStart = "shift_start", deliver, morning, week, shiftHours = "shift_hours", evening
        case calendar, rotation, uniform, overrides
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = c.optional(.source)
        shiftStart = c.optional(.shiftStart)
        deliver = c.lenient(.deliver, "off")
        morning = c.lenient(.morning, "07:00")
        week = c.lenient(.week, [:])
        shiftHours = c.optional(.shiftHours)
        evening = c.optional(.evening)
        calendar = c.optional(.calendar)
        rotation = c.optional(.rotation)
        uniform = c.lenient(.uniform, false)
        overrides = c.lenient(.overrides, [:])
    }

    public static func parseTime(_ text: String?) -> (Int, Int)? {
        guard let parts = text?.split(separator: ":"), parts.count >= 2,
              let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return (h, m)
    }

    /// When today's suggestion is due: the morning time, or an hour before the shift.
    public var deliveryTime: (Int, Int)? {
        switch deliver {
        case "morning": return Self.parseTime(morning) ?? (7, 0)
        case "before_shift":
            guard let (h, m) = Self.parseTime(shiftStart) else { return Self.parseTime(morning) ?? (7, 0) }
            let minutes = (h * 60 + m - 60 + 24 * 60) % (24 * 60)
            return (minutes / 60, minutes % 60)
        default: return nil
        }
    }
}

// MARK: - v0.3.5 drafts and v0.3.6 weather source

/// `draft` on a bulk-add draft: what the AI read and similar garments.
public struct DraftInfo: Codable, Sendable, Hashable {
    public var created: String?
    /// `ai` or `none`.
    public var readBy: String
    public var fieldsRead: [String]
    public var duplicates: Duplicates?

    public init(created: String? = nil, readBy: String = "none", fieldsRead: [String] = [], duplicates: Duplicates? = nil) {
        self.created = created
        self.readBy = readBy
        self.fieldsRead = fieldsRead
        self.duplicates = duplicates
    }

    enum CodingKeys: String, CodingKey { case created, readBy = "read_by", fieldsRead = "fields_read", duplicates }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        created = c.optional(.created)
        readBy = c.lenient(.readBy, "none")
        fieldsRead = c.lenient(.fieldsRead, [])
        duplicates = c.optional(.duplicates)
    }

    /// "Read by AI: brand, size, colour".
    public var readText: String? {
        guard readBy == "ai", !fieldsRead.isEmpty else { return readBy == "ai" ? "Read by AI" : nil }
        return "Read by AI: " + fieldsRead.map { $0 == "colors" ? "colour" : $0.replacingOccurrences(of: "_", with: " ") }
            .joined(separator: ", ")
    }
}

/// `data.weather` (v0.3.6): the chosen weather entity and its forecast types.
public struct WeatherSource: Codable, Sendable, Hashable {
    public var entity: String?
    public var name: String?
    public var available: Bool
    public var hourly: Bool
    public var twiceDaily: Bool
    public var daily: Bool
    /// With no entity chosen: the server's suggestion.
    public var recommended: Recommended?

    public struct Recommended: Codable, Sendable, Hashable {
        public var entity: String?
        public var name: String?
    }

    public init(entity: String? = nil, name: String? = nil, available: Bool = false, hourly: Bool = false,
                twiceDaily: Bool = false, daily: Bool = false, recommended: Recommended? = nil) {
        self.entity = entity
        self.name = name
        self.available = available
        self.hourly = hourly
        self.twiceDaily = twiceDaily
        self.daily = daily
        self.recommended = recommended
    }

    enum CodingKeys: String, CodingKey { case entity, name, available, hourly, twiceDaily = "twice_daily", daily, recommended }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entity = c.optional(.entity)
        name = c.optional(.name)
        available = c.lenient(.available, false)
        hourly = c.lenient(.hourly, false)
        twiceDaily = c.lenient(.twiceDaily, false)
        daily = c.lenient(.daily, false)
        recommended = c.optional(.recommended)
    }

    /// "Hourly, twice daily".
    public var forecastTypes: String {
        let types = [hourly ? "hourly" : nil, twiceDaily ? "twice daily" : nil, daily ? "daily" : nil].compactMap { $0 }
        return types.isEmpty ? "No forecast" : types.joined(separator: ", ").capitalized(with: nil).replacingOccurrences(of: ", ", with: ", ")
    }
}
