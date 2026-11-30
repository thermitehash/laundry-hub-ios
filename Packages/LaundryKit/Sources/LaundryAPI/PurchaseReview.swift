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
                                     fields: [String: String?]) -> LaundryCommand {
        var params: [String: JSONValue] = ["card_id": .string(card), "care": care.json]
        if let value = owner.json { params["owner"] = value }
        params["size"] = size.map(JSONValue.string) ?? .null
        params["fields"] = .object(fields.mapValues { $0.map(JSONValue.string) ?? .null })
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
        self.added = added
        self.seen = seen.contains(card.id) ? seen : seen + [card.id]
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
        for key in ["brand", "color", "material", "care"] {
            let text = value(key).trimmingCharacters(in: .whitespacesAndNewlines)
            fields[key] = text.isEmpty ? nil : text
        }
        let name = value("name").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { fields["name"] = name }
        let size = value("size").trimmingCharacters(in: .whitespacesAndNewlines)
        return .newGarmentFromReview(cardID, owner: isMember ? .omit : .set(owner),
                                     size: size.isEmpty ? nil : String(size.prefix(20)), care: care, fields: fields)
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
