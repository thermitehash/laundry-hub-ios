import Foundation

/// v0.3.0–v0.3.4 commands (docs/app-api.md).
public extension LaundryCommand {
    // MARK: Outings and the pile (v0.3.0, wear_tracking)

    /// An out garment back to its closet (`closet`) or to the laundry (`laundry`).
    /// v0.3.20 (`standby_manual`): on the standby pile by hand.
    static func standby(_ garment: String) -> LaundryCommand {
        .init("garment/standby", ["garment_id": .string(garment)])
    }
    /// v0.3.29 (`garment_structured`): the review's pickers on a garment; the server saves
    /// only the sections that changed.
    static func garmentStructured(_ garment: String, _ values: StructuredValues, blend: Bool) -> LaundryCommand {
        .init("garment/structured", ["garment_id": .string(garment), "review": values.json(blend: blend)])
    }
    static func pileAction(_ garment: String, _ action: String) -> LaundryCommand {
        .init("garment/pile_action", ["garment_id": .string(garment), "action": .string(action)])
    }

    // MARK: Fit (v0.3.0, fit)

    /// `tightness` and `length` -2…2 (0 = just right), `look` 1…5, `still_fits` for children.
    static func fitAnswer(_ garment: String, tightness: Int? = nil, length: Int? = nil, look: Int? = nil,
                          stillFits: Bool? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment)]
        if let tightness { params["tightness"] = .number(Double(tightness)) }
        if let length { params["length"] = .number(Double(length)) }
        if let look { params["look"] = .number(Double(look)) }
        if let stillFits { params["still_fits"] = .bool(stillFits) }
        return .init("fit/answer", params)
    }

    static func fitSkip(_ garment: String) -> LaundryCommand { .init("fit/skip", ["garment_id": .string(garment)]) }
    static func fitRetireDismiss(_ garment: String) -> LaundryCommand {
        .init("fit/retire_dismiss", ["garment_id": .string(garment)])
    }

    /// Pause fit questions for 30 days.
    static func fitPause(owner: String?) -> LaundryCommand {
        var params: [String: JSONValue] = [:]
        if let owner { params["owner"] = .string(owner) }
        return .init("fit/pause", params)
    }

    /// `owner/settings`: send only what changes (members: their own person). No changes = read.
    static func ownerSettings(owner: String?, _ changes: [String: JSONValue] = [:]) -> LaundryCommand {
        var params = changes
        if let owner { params["owner"] = .string(owner) }
        return .init("owner/settings", params)
    }

    // MARK: Suggestions (v0.3.1, suggestions)

    /// `context`: auto, work, off, uniform, occasion, athletic. `refresh: false` returns the latest.
    static func suggest(owner: String?, context: String = "auto", refresh: Bool = true) -> LaundryCommand {
        var params: [String: JSONValue] = ["context": .string(context), "refresh": .bool(refresh)]
        if let owner { params["owner"] = .string(owner) }
        return .init("suggest/get", params)
    }

    static func suggestRespond(owner: String?, outfit: String, response: String) -> LaundryCommand {
        var params: [String: JSONValue] = ["outfit_id": .string(outfit), "response": .string(response)]
        if let owner { params["owner"] = .string(owner) }
        return .init("suggest/respond", params)
    }

    /// v0.3.28 (`wearing_today`): replaces the person's pick for today; empty goes back to suggestions.
    static func setWearing(owner: String, _ garments: [String]) -> LaundryCommand {
        .init("wearing/set", ["owner": .string(owner), "garment_ids": .array(garments.map(JSONValue.string))])
    }

    /// v0.3.23: the dashboard card's data. Read here for `wearing`, which `changes` doesn't carry.
    static func outfitCard(people: [String]) -> LaundryCommand {
        .init("outfit_card", ["people": .array(people.map(JSONValue.string))])
    }

    static func stats(owner: String?) -> LaundryCommand {
        .init("stats/get", owner.map { ["owner": .string($0)] } ?? [:])
    }

    // MARK: Keep, store, donate, sell (v0.3.1, donate_sell)

    /// `keep`, `store`, `donate` or `sell` (sell writes a listing and sets `for_sale`).
    static func stillWant(_ garment: String, _ choice: String) -> LaundryCommand {
        .init("garment/still_want", ["garment_id": .string(garment), "choice": .string(choice)])
    }

    static func lifecycle(_ garment: String, _ value: Lifecycle) -> LaundryCommand {
        .init("garment/lifecycle", ["garment_id": .string(garment), "lifecycle": .string(value.rawValue)])
    }

    /// Write or rewrite the sale listing.
    static func listing(_ garment: String) -> LaundryCommand { .init("garment/listing", ["garment_id": .string(garment)]) }

    // MARK: Try-ons and returns (v0.3.2, tryons)

    static func tryonList(owner: String?) -> LaundryCommand {
        .init("tryon/list", owner.map { ["owner": .string($0)] } ?? [:])
    }

    /// "Tried — returning" on a purchase card (the card is archived).
    /// 0.3.9 (`tryon_assign`): an unassigned card is assigned to `owner` first
    /// (admins), or to the acting person. `owner_needed`, `unauthorized`.
    static func tryonFromCard(_ card: String, owner: String? = nil, reasons: [String] = [], note: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["card_id": .string(card)]
        if let owner { params["owner"] = .string(owner) }
        if !reasons.isEmpty { params["reasons"] = JSONValue(reasons) }
        if let note, !note.isEmpty { params["note"] = .string(note) }
        return .init("tryon/from_card", params)
    }

    /// "Returned it": lifecycle becomes `returned` and the tags are freed.
    static func garmentReturned(_ garment: String, reasons: [String] = [], note: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment)]
        if !reasons.isEmpty { params["reasons"] = JSONValue(reasons) }
        if let note, !note.isEmpty { params["note"] = .string(note) }
        return .init("garment/returned", params)
    }

    static func tryonUpdate(_ tryon: String, outcome: String? = nil, reasons: [String]? = nil, note: String? = nil,
                            size: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["tryon_id": .string(tryon)]
        if let outcome { params["outcome"] = .string(outcome) }
        if let reasons { params["reasons"] = JSONValue(Array(reasons.prefix(5))) }
        if let note { params["note"] = .string(note) }
        if let size { params["size"] = .string(size) }
        return .init("tryon/update", params)
    }

    static func tryonDelete(_ tryon: String) -> LaundryCommand { .init("tryon/delete", ["tryon_id": .string(tryon)]) }

    /// "Tried on in store": `not_bought`, or `kept` (also creates an untagged garment).
    static func tryonAdd(owner: String?, store: String?, name: String?, brand: String?, size: String?, price: Double?,
                         currency: String? = nil, outcome: String, reasons: [String], note: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["outcome": .string(outcome), "reasons": JSONValue(Array(reasons.prefix(5)))]
        for (key, value) in [("owner", owner), ("store", store), ("name", name), ("brand", brand), ("size", size),
                             ("currency", currency), ("note", note)] {
            if let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { params[key] = .string(value) }
        }
        if let price { params["price"] = .number(price) }
        return .init("tryon/add", params)
    }

    /// A label or price-tag photo (base64), read by the server's AI and deleted.
    static func tryonReadLabel(owner: String?, jpeg: Data) -> LaundryCommand {
        var params: [String: JSONValue] = ["content_type": "image/jpeg", "data": .string(jpeg.base64EncodedString())]
        if let owner { params["owner"] = .string(owner) }
        return .init("tryon/read_label", params)
    }

    // MARK: Smart add (v0.3.4, smart_add)

    static func importPreview(url: String, size: String? = nil, owner: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["url": .string(url)]
        if let size { params["size"] = .string(size) }
        if let owner { params["owner"] = .string(owner) }
        return .init("import/preview", params)
    }

    static func importScreenshot(jpeg: Data, url: String?, owner: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["content_type": "image/jpeg", "data": .string(jpeg.base64EncodedString())]
        if let url { params["url"] = .string(url) }
        if let owner { params["owner"] = .string(owner) }
        return .init("import/screenshot", params)
    }

    /// 1–3 photos (front, label, care tag) → a preview. Only the first photo is kept.
    static func fromPhotos(_ jpegs: [Data], owner: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = [
            "photos": .array(jpegs.prefix(3).map { ["content_type": "image/jpeg", "data": .string($0.base64EncodedString())] }),
        ]
        if let owner { params["owner"] = .string(owner) }
        return .init("garment/from_photos", params)
    }

    /// Save a preview: a new untagged garment, or onto `garment` when given.
    static func importSave(token: String, garment: String? = nil, owner: String? = nil,
                           edits: [String: JSONValue] = [:], images: [Int]? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["token": .string(token)]
        if let garment { params["garment_id"] = .string(garment) }
        if let owner { params["owner"] = .string(owner) }
        if !edits.isEmpty { params["edits"] = .object(edits) }
        if let images { params["images"] = .array(images.map { .number(Double($0)) }) }
        return .init("import/save", params)
    }

    /// Re-read the garment's product link: fills empty fields only.
    static func refreshFromLink(_ garment: String) -> LaundryCommand {
        .init("garment/refresh_from_link", ["garment_id": .string(garment)])
    }

    /// Bulk add: `list`, `create` (up to 20 photos), `edit`, `keep` (v0.3.5: with optional `edits`) or `discard`.
    /// `edits`: name, brand, size, color, material, care, type, subtype, wash_bin, dry_type (owner: admins only).
    static func drafts(_ action: String, photos: [Data] = [], garmentIDs: [String] = [], edits: [String: JSONValue] = [:],
                       owner: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["action": .string(action)]
        if !edits.isEmpty { params["edits"] = .object(edits) }
        if !photos.isEmpty {
            params["photos"] = .array(photos.prefix(20).map { ["content_type": "image/jpeg", "data": .string($0.base64EncodedString())] })
        }
        if !garmentIDs.isEmpty { params["garment_ids"] = JSONValue(garmentIDs) }
        if let owner { params["owner"] = .string(owner) }
        return .init("garment/drafts", params)
    }
}
