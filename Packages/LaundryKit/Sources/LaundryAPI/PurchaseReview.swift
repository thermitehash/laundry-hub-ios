import Foundation

// Laundry Hub v0.3.16 (app 1.7): review one purchase card at a time, prefilled
// from the order email (capability `purchase_prefill`, docs/app-api.md
// "Purchase review, one card at a time"). The server does all parsing and
// suggesting; the app only shows what it sends, tagged with its `source`.

/// One prefilled value: `{value, source, ...}`. `size` adds `label`, `system`,
/// `cut`, `note` and `raw`; `wash_bin` / `dry_type` add `basis`.
public struct ReviewField: Codable, Sendable, Hashable {
    /// What the review shows ("L Tall", "Darks' zone id", "2").
    public var value: String
    /// `email` or `suggested` (anything newer is kept as sent).
    public var source: String?
    /// `wash_bin` / `dry_type`: `care`, `material` or `history`.
    public var basis: String?
    // `size` only: the closet's size format and the email's own text.
    public var label: String?
    public var system: String?
    public var cut: String?
    public var note: String?
    public var raw: String?

    public init(value: String, source: String? = nil, basis: String? = nil, label: String? = nil, system: String? = nil,
                cut: String? = nil, note: String? = nil, raw: String? = nil) {
        self.value = value
        self.source = source
        self.basis = basis
        self.label = label
        self.system = system
        self.cut = cut
        self.note = note
        self.raw = raw
    }

    enum CodingKeys: String, CodingKey { case value, source, basis, label, system, cut, note, raw }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `quantity` comes as a number; everything else as text.
        if let text = try? c.decode(String.self, forKey: .value) {
            value = text
        } else if let number = try? c.decode(Double.self, forKey: .value) {
            value = number.rounded() == number ? String(Int(number)) : String(number)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "no value")
        }
        source = c.optional(.source)
        basis = c.optional(.basis)
        label = c.optional(.label)
        system = c.optional(.system)
        cut = c.optional(.cut)
        note = c.optional(.note)
        raw = c.optional(.raw)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(value, forKey: .value)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(basis, forKey: .basis)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(system, forKey: .system)
        try c.encodeIfPresent(cut, forKey: .cut)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(raw, forKey: .raw)
    }

    /// The tag beside the field: exactly what `source` says, nothing guessed.
    public var tag: String? { ReviewField.tag(for: source) }

    public static func tag(for source: String?) -> String? {
        switch source {
        case nil, "": nil
        case "email": "from email"
        case "suggested": "suggested"
        case let other?: other.replacingOccurrences(of: "_", with: " ")
        }
    }
}

/// `review_fields` / `fields`: one entry per field the email (or a suggestion)
/// gave. A malformed entry is skipped, not fatal; missing fields stay blank.
public struct ReviewFields: Codable, Sendable, Hashable {
    public var fields: [String: ReviewField]

    public init(_ fields: [String: ReviewField] = [:]) { self.fields = fields }

    public subscript(_ key: String) -> ReviewField? {
        get { fields[key] }
        set { fields[key] = newValue }
    }

    public var isEmpty: Bool { fields.isEmpty }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Lossy<ReviewField>].self)
        fields = raw.compactMapValues(\.value)
        if fields.count < raw.count { DecodeIssues.record(dropped: raw.count - fields.count, of: "ReviewField") }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(fields)
    }
}

/// `purchases/review_values` → `{card_id, owner, fields}`.
public struct ReviewValues: Codable, Sendable, Hashable {
    public var cardID: String
    public var owner: String?
    public var fields: ReviewFields

    public init(cardID: String, owner: String?, fields: ReviewFields) {
        self.cardID = cardID
        self.owner = owner
        self.fields = fields
    }

    enum CodingKeys: String, CodingKey { case cardID = "card_id", owner, fields }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cardID = c.lenient(.cardID, "")
        owner = c.optional(.owner)
        fields = c.lenient(.fields, ReviewFields())
    }
}

/// `owner` on `review_values` / `new_garment`: left out (the card's owner, or the
/// member themselves), a person, or `null` ("No owner", admins only).
public enum ReviewOwner: Sendable, Hashable {
    case omit
    case set(String?)

    var json: JSONValue? {
        switch self {
        case .omit: nil
        case .set(let owner): owner.map(JSONValue.string) ?? .null
        }
    }
}

public extension LaundryCommand {
    /// 0.3.16: the review's prefill for the chosen owner (wash bin / dry type for that person).
    static func reviewValues(_ card: String, owner: ReviewOwner = .omit) -> LaundryCommand {
        var params: [String: JSONValue] = ["card_id": .string(card)]
        if let value = owner.json { params["owner"] = value }
        return .init("purchases/review_values", params)
    }

    /// 0.3.16: one garment from the review (one unit of the card). `fields` holds the
    /// values the user confirmed or edited; `nil` clears one, a missing key leaves it.
    static func newGarmentFromReview(_ card: String, owner: ReviewOwner = .omit, size: String?, care: CareChoice,
                                     fields: [String: String?], review: JSONValue? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["card_id": .string(card), "care": care.json]
        if let value = owner.json { params["owner"] = value }
        params["size"] = size.map(JSONValue.string) ?? .null
        params["fields"] = .object(fields.mapValues { $0.map(JSONValue.string) ?? .null })
        // 0.3.18 `structured_review`: the pickers' values (size, colors, materials, care symbols...).
        if let review { params["review"] = review }
        return .init("purchases/new_garment", params)
    }
}

/// The review of one purchase card (closet.js purchaseReview), as plain state so
/// it can be tested without the UI. Owner (admins) → details → care → finish;
/// each pass adds one garment, and nothing finishes on its own.
public struct PurchaseReviewState: Sendable, Hashable {
    public enum Step: String, Sendable, Hashable, CaseIterable {
        case owner, details, care, finish
        /// After "Tag it now": waiting for the tag, with Next / Done.
        case tag
        /// After "Wardrobe only" when this order has more: Next / Done.
        case added
    }

    /// The text fields of the details step, in order.
    public static let textFields = ["name", "brand", "size", "color", "material", "care"]
    public static let careFields = ["wash_bin", "dry_type"]

    public var cardID: String
    public var orderKey: String?
    public var step: Step
    public var isMember: Bool
    /// The chosen owner (admins). Preselected to the signed-in person; kept for the
    /// rest of this review when moving to the next item.
    public var owner: String?
    /// The values shown, keyed by field (`name`…`care`, `wash_bin`, `dry_type`). "" = blank.
    public var values: [String: String]
    /// Each field's server `source` while it's unedited.
    public var sources: [String: String]
    /// Wash bin / dry type the user picked (a later `review_values` doesn't overwrite them).
    public var touched: Set<String> = []
    public var decideCareLater = false
    /// Garments added in this review.
    public var added = 0
    /// Cards already opened in this review (the next item in the order is another one).
    public var seen: [String]
    public var garmentID: String?
    public var garmentName: String?
    /// 0.3.18: the pickers' values (nil before 0.3.18: the text fields above are used).
    public var structured: StructuredValues?
    /// Each picker's server `source` while it's unchanged (`kind`, `size`, `colors`...).
    public var structuredSources: [String: String] = [:]
    /// Blend percentages shown and sent.
    public var blend = false
    /// The picked color whose shades are shown.
    public var colorFocus: Int?

    public init(card: PurchaseCard, isMember: Bool, me: String?, carryOwner: String?? = nil,
                added: Int = 0, seen: [String] = []) {
        cardID = card.id
        orderKey = card.orderKey
        self.isMember = isMember
        step = isMember ? .details : .owner
        if isMember { owner = me } else if let carried = carryOwner { owner = carried } else { owner = me }
        let fields = card.reviewFields ?? ReviewFields()
        var values: [String: String] = [:]
        var sources: [String: String] = [:]
        for key in Self.textFields + Self.careFields {
            values[key] = fields[key]?.value ?? ""
            if let field = fields[key], let source = field.source { sources[key] = source }
        }
        self.values = values
        self.sources = sources
        if let start = card.reviewStructured?.values.start {
            structured = start.values
            structuredSources = start.sources
            blend = start.values.materials.contains { $0.percent != nil }
            colorFocus = start.values.colors.isEmpty ? nil : 0
        }
        self.added = added
        self.seen = seen.contains(card.id) ? seen : seen + [card.id]
    }

    /// 1.18 (Laundry Hub 0.3.29 `garment_structured`): the review's pickers on a garment's page,
    /// opened with what the garment has saved (its `structured`).
    public init(garment id: String, values: StructuredValues) {
        cardID = "garment:\(id)"
        orderKey = nil
        isMember = false
        step = .details
        owner = nil
        self.values = [:]
        sources = [:]
        seen = []
        garmentID = id
        structured = values
        blend = values.materials.contains { $0.percent != nil }
        colorFocus = values.colors.isEmpty ? nil : 0
    }

    /// 1.11 (15): the choices so far, kept when the review is cancelled (the item isn't added).
    public var draft: ReviewDraft {
        ReviewDraft(cardID: cardID, step: [.tag, .added].contains(step) ? nil : step.rawValue, owner: owner,
                    values: values, sources: sources, touched: touched, decideCareLater: decideCareLater,
                    structured: structured, structuredSources: structuredSources, blend: blend)
    }

    /// Picks up a cancelled review of this card where it was left.
    public mutating func restore(_ draft: ReviewDraft) {
        guard draft.cardID == cardID else { return }
        if !isMember { owner = draft.owner }
        values.merge(draft.values) { _, saved in saved }
        sources = draft.sources
        touched = draft.touched
        decideCareLater = draft.decideCareLater
        if structured != nil, let saved = draft.structured {
            structured = saved
            structuredSources = draft.structuredSources
            blend = draft.blend
            colorFocus = saved.colors.isEmpty ? nil : 0
        }
        if let raw = draft.step, let saved = Step(rawValue: raw), steps.contains(saved) { step = saved }
    }

    /// The steps shown as dots (members skip "Whose is it?").
    public var steps: [Step] { isMember ? [.details, .care, .finish] : [.owner, .details, .care, .finish] }

    public func value(_ field: String) -> String { values[field] ?? "" }
    public func tag(_ field: String) -> String? { ReviewField.tag(for: sources[field]) }

    /// Editing a field drops its tag; setting the same value keeps it.
    public mutating func set(_ field: String, _ value: String) {
        guard value != self.value(field) else { return }
        values[field] = value
        sources[field] = nil
        if Self.careFields.contains(field) { touched.insert(field) }
    }

    /// The owner step's `review_values`: wash bin and dry type for that person,
    /// unless the user already picked them.
    public mutating func apply(_ result: ReviewValues) {
        for key in Self.careFields where !touched.contains(key) {
            values[key] = result.fields[key]?.value ?? ""
            sources[key] = result.fields[key]?.source
        }
    }

    /// The `purchases/new_garment` for this pass.
    public var command: LaundryCommand {
        let washBin = value("wash_bin"), dryType = value("dry_type")
        let care: CareChoice = decideCareLater ? .later
            : (washBin.isEmpty && dryType.isEmpty) ? .accept
            : .chosen(washBin: washBin.isEmpty ? nil : washBin, dryType: dryType.isEmpty ? nil : dryType)
        var fields: [String: String?] = [:]
        // 0.3.18: color, material and care come from the pickers (the server writes the care words).
        for key in structured == nil ? ["brand", "color", "material", "care"] : ["brand"] {
            let text = value(key).trimmingCharacters(in: .whitespacesAndNewlines)
            fields[key] = text.isEmpty ? nil : text
        }
        let name = value("name").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { fields["name"] = name }
        if let structured {
            return .newGarmentFromReview(cardID, owner: isMember ? .omit : .set(owner), size: nil, care: care,
                                         fields: fields, review: structured.json(blend: blend))
        }
        let size = value("size").trimmingCharacters(in: .whitespacesAndNewlines)
        return .newGarmentFromReview(cardID, owner: isMember ? .omit : .set(owner),
                                     size: size.isEmpty ? nil : String(size.prefix(20)), care: care, fields: fields)
    }

    // MARK: 0.3.18 pickers

    /// The tag beside a picker, exactly as its source says.
    public func structuredTag(_ field: String) -> String? {
        switch structuredSources[field] {
        case "name": "from name"
        case "store": "from store"
        case let other: ReviewField.tag(for: other)
        }
    }

    /// Change one picker's values; the change drops its tag.
    public mutating func edit(_ field: String, _ change: (inout StructuredValues) -> Void) {
        guard var values = structured else { return }
        change(&values)
        guard values != structured else { return }
        structured = values
        structuredSources[field] = nil
    }

    /// A kind of item: its own size systems and Fit & shape rows (others are dropped).
    public mutating func setKind(_ kind: String?, vocabulary: ReviewVocabulary) {
        edit("kind") { v in
            v.kind = v.kind == kind ? nil : kind
            let rows = Set((vocabulary.kind(v.kind)?.shape ?? []).map(\.key))
            v.shape = v.shape.filter { rows.contains($0.key) }
            if let size = v.size, !vocabulary.sizeSystems(for: v.kind).contains(size.system) { v.size = nil }
        }
    }

    /// Tap a color: add it (up to `max`), focus it for shades, or drop it when
    /// it already has focus. With a shade (a suggestion or a camera match), set it.
    /// Returns false when `max` colors are already picked.
    @discardableResult
    public mutating func tapColor(_ family: String, shade: String? = nil, max: Int) -> Bool {
        guard let colors = structured?.colors else { return true }
        if let i = colors.firstIndex(where: { $0.family == family }) {
            if let shade {
                edit("colors") { $0.colors[i].shade = shade }
                colorFocus = i
            } else if colorFocus == i {
                edit("colors") { $0.colors.remove(at: i) }
                colorFocus = (structured?.colors.isEmpty ?? true) ? nil : 0
            } else {
                colorFocus = i
            }
            return true
        }
        guard colors.count < max else { return false }
        edit("colors") { $0.colors.append(ReviewColor(family: family, shade: shade)) }
        colorFocus = (structured?.colors.count ?? 1) - 1
        return true
    }

    /// Tap a shade of the focused color (again to clear it).
    public mutating func tapShade(_ shade: String) {
        guard let i = colorFocus, let colors = structured?.colors, colors.indices.contains(i) else { return }
        let color = colors[i]
        edit("colors") { $0.colors[i].shade = color.shade == shade ? nil : shade }
    }

    /// Tap a material: on or off (up to `max`). Returns false when full.
    @discardableResult
    public mutating func tapMaterial(_ name: String, max: Int, onlyAdd: Bool = false) -> Bool {
        guard let materials = structured?.materials else { return true }
        if materials.contains(where: { $0.name == name }) {
            if !onlyAdd { edit("materials") { $0.materials.removeAll { $0.name == name } } }
            return true
        }
        guard materials.count < max else { return false }
        edit("materials") { $0.materials.append(ReviewMaterial(name: name)) }
        return true
    }

    /// One Fit & shape row (tap the picked choice again to clear it).
    public mutating func tapShape(_ row: String, _ value: String) {
        edit("shape") { v in v.shape[row] = v.shape[row] == value ? nil : value }
    }

    /// The size pickers (the panel's rvSize): a new system starts fresh in US
    /// sizes; a gender keeps the width; a new country clears the size; length and
    /// width clear when tapped again.
    public mutating func pickSize(_ field: String, _ value: String) {
        edit("size") { v in
            var size = v.size ?? ReviewSize(system: "")
            switch field {
            case "system":
                guard size.system != value else { return }
                size = ReviewSize(system: value, label: value == "one-size" ? "One size" : nil, region: "US")
            case "gender":
                size = ReviewSize(system: "shoe", region: value == "kids" ? "US" : (size.region ?? "US"), gender: value,
                                  width: size.width)
            case "region":
                size.region = value
                size.label = nil
            case "label":
                size.label = value
            case "length":
                size.length = size.length == value ? nil : value
            case "width":
                size.width = size.width == value ? nil : value
            default:
                return
            }
            v.size = size
        }
    }

    /// Waist or inseam in whole inches (nil clears it).
    public mutating func setInches(_ field: String, _ value: Int?) {
        edit("size") { v in
            var size = v.size?.system == "waist-inseam" ? v.size! : ReviewSize(system: "waist-inseam")
            if field == "waist" { size.waist = value } else if field == "inseam" { size.inseam = value }
            v.size = size
        }
    }

    /// A size "as printed" (up to 20 characters).
    public mutating func setPrintedSize(_ text: String) {
        edit("size") { v in v.size = ReviewSize(system: "other", label: String(text.prefix(20))) }
    }

    /// Blend on with percentages that don't add up to 100 can't be sent.
    public var blendIsValid: Bool {
        guard blend, let materials = structured?.materials, !materials.isEmpty else { return true }
        return materials.allSatisfy { ($0.percent ?? 0) > 0 } && materials.reduce(0) { $0 + ($1.percent ?? 0) } == 100
    }

    public mutating func tapCare(_ code: String, vocabulary: ReviewVocabulary) {
        edit("care_symbols") { $0.careSymbols = vocabulary.toggleCare(code, in: $0.careSymbols) }
    }

    /// "Next item in this order": the same card while units remain, then another
    /// waiting card with the same `order_key` not yet opened in this review.
    public static func nextInOrder(cardID: String, orderKey: String?, seen: [String],
                                   in cards: [PurchaseCard]) -> PurchaseCard? {
        if let same = cards.first(where: { $0.id == cardID && $0.isWaiting && $0.unmatchedUnits > 0 }) { return same }
        guard let orderKey, !orderKey.isEmpty else { return nil }
        return cards.first { $0.orderKey == orderKey && $0.isWaiting && $0.unmatchedUnits > 0 && !seen.contains($0.id) }
    }

    public func nextInOrder(in cards: [PurchaseCard]) -> PurchaseCard? {
        Self.nextInOrder(cardID: cardID, orderKey: orderKey, seen: seen, in: cards)
    }

    /// A fresh pass on `card` (the next unit or the next item), keeping the owner,
    /// the count and the cards seen.
    public func next(_ card: PurchaseCard, me: String?) -> PurchaseReviewState {
        PurchaseReviewState(card: card, isMember: isMember, me: me, carryOwner: .some(owner), added: added, seen: seen)
    }
}


/// A cancelled review's choices for one card, kept on this iPhone until the item is added.
public struct ReviewDraft: Codable, Sendable, Hashable {
    public var cardID: String
    public var step: String?
    public var owner: String?
    public var values: [String: String]
    public var sources: [String: String]
    public var touched: Set<String>
    public var decideCareLater: Bool
    public var structured: StructuredValues?
    public var structuredSources: [String: String]
    public var blend: Bool
}
