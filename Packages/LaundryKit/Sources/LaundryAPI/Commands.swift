import Foundation

/// A websocket command: `laundry_hub/<name>` plus parameters. Codable so it
/// can sit in the outbox and be replayed exactly.
public struct LaundryCommand: Codable, Sendable, Hashable {
    public var name: String
    public var params: [String: JSONValue]

    public init(_ name: String, _ params: [String: JSONValue] = [:]) {
        self.name = name
        self.params = params
    }

    public var type: String { "laundry_hub/\(name)" }

    /// The garment this command changes (for `if_rev` and conflicts).
    public var garmentID: String? { params["garment_id"]?.stringValue }
    /// The purchase card this command changes.
    public var cardID: String? { params["card_id"]?.stringValue }

    /// Whether the command mutates server state (gets `if_rev`, goes through the outbox).
    public var isMutating: Bool { !Self.readOnly.contains(name) }

    static let readOnly: Set<String> = [
        "api_info", "data", "changes", "subscribe", "photo/url", "purchases/suggest", "import_product_url", "hello",
        "unknown/link_candidates", "garment/attach_cancel",
        // v0.3: reads, previews and AI reads (sent directly, never queued)
        "suggest/get", "stats/get", "tryon/list", "tryon/read_label", "import/preview", "import/screenshot",
        "garment/from_photos",
        // v0.3.7 / v0.3.8 reads
        "care/rules", "load/plan", "washer/devices", "washer/detect", "washer/power_candidates",
        // v0.3.15
        "garment/list",
        // v0.3.16
        "purchases/review_values",
        // v0.3.23
        "outfit_card",
    ]

    /// Writes sent without `if_rev`: their effect doesn't depend on the record's other fields.
    public static let revFree: Set<String> = [
        "fit/answer", "fit/skip", "fit/pause", "fit/retire_dismiss", "garment/pile_action", "suggest/respond",
        // v0.3.20: the standby pile by hand.
        "garment/standby",
        "tryon/update", "tryon/delete", "owner/settings",
        // v0.3.7: confirming care sets only the fields it names.
        "care/confirm",
    ]

    /// Writes that only accept `if_rev` from Laundry Hub 0.3.17 (capability `if_rev_all`).
    /// Older servers refuse the key, so these go without it there.
    public static let revNeedsIfRevAll: Set<String> = [
        "tryon/from_card", "tryon/add", "tryon/update", "tryon/delete", "purchases/new_garment",
        "purchases/retry_unreadable", "purchases/cleanup_seen", "purchases/reclassify",
        "fit/skip", "fit/retire_dismiss", "fit/pause", "owner/settings", "suggest/respond",
        "garment/listing", "garment/drafts", "garment/assign_unowned",
        "care/bulk_confirm", "care/undo_learned", "care/suggest", "care/rule_delete", "zone/settings",
        "washer/calibrate", "washer/config", "load/start", "load/done", "load/pause", "load/dry_set", "load/cancel",
    ]

    /// Copy with `if_rev` set.
    public func withIfRev(_ rev: Int?) -> LaundryCommand {
        var copy = self
        copy.params["if_rev"] = rev.map { .number(Double($0)) } ?? nil
        if rev == nil { copy.params.removeValue(forKey: "if_rev") }
        return copy
    }

    public var ifRev: Int? { params["if_rev"]?.intValue }
}

/// Every command from websocket.py (v0.2.2) and app-api.md (v0.2.3).
public extension LaundryCommand {
    // Read
    static let apiInfo = LaundryCommand("api_info")
    static let data = LaundryCommand("data")
    static func changes(since rev: Int) -> LaundryCommand { .init("changes", ["since_rev": .number(Double(rev))]) }
    static let subscribe = LaundryCommand("subscribe")
    static func photoURL(garmentID: String, filename: String, size: PhotoSize) -> LaundryCommand {
        .init("photo/url", ["garment_id": .string(garmentID), "filename": .string(filename), "size": .string(size.rawValue)])
    }

    // Taps
    static func tap(uid: String, deviceName: String?, action: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["uid": .string(uid), "source": "phone"]
        if let deviceName { params["device_name"] = .string(deviceName) }
        if let action { params["action"] = .string(action) }
        return .init("tap", params)
    }

    // Garments
    /// `uid` nil creates an untagged garment (v0.2.8, `untagged_garments`); `location` must then be empty.
    static func createGarment(uid: String?, name: String, washBin: String, dryType: String, owner: String?,
                              notes: String?, location: String?) -> LaundryCommand {
        var params: [String: JSONValue] = [
            "name": .string(name), "wash_bin": .string(washBin), "dry_type": .string(dryType),
            "owner": JSONValue(owner), "notes": JSONValue(notes),
        ]
        if let uid, !uid.isEmpty {
            params["uid"] = .string(uid)
            params["location"] = JSONValue(location)
        }
        return .init("garment/create", params)
    }

    // Tags and wears (v0.2.8)
    /// Untagged garments: `to_laundry` or `put_away` (clean).
    static func manualState(_ garment: String, _ action: String, closet: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment), "action": .string(action)]
        if let closet { params["closet"] = .string(closet) }  // v0.3.19 (manage_closets): put away there
        return .init("garment/manual_state", params)
    }

    /// With `uid`: attach now (`move` takes it from another garment). Without: link the next unknown tap (2 min).
    static func attachTag(_ garment: String, uid: String? = nil, replace: Bool = false, move: Bool = false) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment), "replace": .bool(replace), "move": .bool(move)]
        if let uid { params["uid"] = .string(uid) }
        return .init("garment/attach_tag", params)
    }

    static func attachCancel(_ garment: String) -> LaundryCommand {
        .init("garment/attach_cancel", ["garment_id": .string(garment)])
    }

    /// One tag, or every tag when `uid` is nil (back to untagged).
    static func removeTag(_ garment: String, uid: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment)]
        if let uid { params["uid"] = .string(uid) }
        return .init("garment/remove_tag", params)
    }

    /// Untagged garments an unknown tag might belong to, likeliest first → `{garments}`.
    static func linkCandidates(uid: String?) -> LaundryCommand {
        var params: [String: JSONValue] = [:]
        if let uid { params["uid"] = .string(uid) }
        return .init("unknown/link_candidates", params)
    }

    static func wear(_ garment: String) -> LaundryCommand { .init("garment/wear", ["garment_id": .string(garment)]) }

    static func wearUndo(_ garment: String, wearID: String) -> LaundryCommand {
        .init("garment/wear_undo", ["garment_id": .string(garment), "wear_id": .string(wearID)])
    }

    /// `garment/update`: name, owner, wash_bin, dry_type, notes, add_uid, remove_uid.
    static func updateGarment(_ id: String, _ changes: [String: JSONValue]) -> LaundryCommand {
        .init("garment/update", changes.merging(["garment_id": .string(id)]) { _, new in new })
    }

    static func deleteGarment(_ id: String) -> LaundryCommand { .init("garment/delete", ["garment_id": .string(id)]) }

    static func setLocation(_ id: String, _ location: LocationKey) -> LaundryCommand {
        setLocation(id, location.rawValue)
    }

    /// v0.3.19: any closet id, `in_wash` or `drying`.
    static func setLocation(_ id: String, _ location: String) -> LaundryCommand {
        .init("garment/set_location", ["garment_id": .string(id), "location": .string(location)])
    }

    static func reassign(field: String, to: String, garmentIDs: [String]) -> LaundryCommand {
        .init("reassign", ["field": .string(field), "to": .string(to), "garment_ids": JSONValue(garmentIDs)])
    }

    /// Bulk commands take `if_revs: {garment_id: rev}` instead of `if_rev`.
    var isBulk: Bool { name == "reassign" || name == "garment/set_field" }

    func withIfRevs(_ revs: [String: Int]) -> LaundryCommand {
        var copy = self
        copy.params["if_revs"] = revs.isEmpty ? nil : .object(revs.mapValues { .number(Double($0)) })
        return copy
    }

    var garmentIDs: [String] { params["garment_ids"]?.arrayValue?.compactMap(\.stringValue) ?? [] }

    /// `garment/wardrobe`: brand, size, purchase, wear_for, uniform.
    static func wardrobe(_ id: String, _ changes: [String: JSONValue]) -> LaundryCommand {
        .init("garment/wardrobe", changes.merging(["garment_id": .string(id)]) { _, new in new })
    }

    static func describeFields(_ id: String, _ fields: [String: JSONValue]) -> LaundryCommand {
        .init("garment/describe_fields", ["garment_id": .string(id), "fields": .object(fields)])
    }

    static func resetField(_ id: String, _ field: String) -> LaundryCommand {
        .init("garment/reset_field", ["garment_id": .string(id), "field": .string(field)])
    }

    static func describe(_ id: String) -> LaundryCommand { .init("garment/describe", ["garment_id": .string(id)]) }

    static func setField(_ ids: [String], field: String, value: JSONValue) -> LaundryCommand {
        .init("garment/set_field", ["garment_ids": JSONValue(ids), "field": .string(field), "value": value])
    }

    // Photos
    static func removePhoto(_ id: String, _ photo: String) -> LaundryCommand {
        .init("photo/remove", ["garment_id": .string(id), "photo": .string(photo)])
    }

    static func reorderPhotos(_ id: String, _ photos: [String]) -> LaundryCommand {
        .init("photo/reorder", ["garment_id": .string(id), "photos": JSONValue(photos)])
    }

    // Import
    static func importURL(_ url: String) -> LaundryCommand { .init("import_product_url", ["url": .string(url)]) }
    static func applyImport(_ id: String, token: String, fields: [String], images: [Int]) -> LaundryCommand {
        .init("import/apply", [
            "garment_id": .string(id), "token": .string(token), "fields": JSONValue(fields),
            "images": .array(images.map { .number(Double($0)) }),
        ])
    }

    // Unknown tags, zones, owners
    static func dismissUnknown(_ uid: String) -> LaundryCommand { .init("unknown/dismiss", ["uid": .string(uid)]) }
    static func flashZone(_ id: String) -> LaundryCommand { .init("zone/flash", ["zone_id": .string(id)]) }

    // v0.3.19: closets (manage_closets) and wash bins (manage_bins). Sent directly, not queued.
    static func closetCreate(name: String) -> LaundryCommand { .init("closet/create", ["name": .string(name)]) }
    static func closetRename(_ id: String, name: String) -> LaundryCommand {
        .init("closet/rename", ["closet_id": .string(id), "name": .string(name)])
    }
    /// v0.3.20 (`closet_people`): exactly these people's default closet (`[]` clears it).
    static func closetAssign(_ id: String, people: [String]) -> LaundryCommand {
        .init("closet/assign", ["closet_id": .string(id), "people": JSONValue(people)])
    }
    /// `moveTo`: another closet's id, `""` for not put away, nil when it's empty.
    static func closetDelete(_ id: String, moveTo: String?) -> LaundryCommand {
        var params: [String: JSONValue] = ["closet_id": .string(id)]
        if let moveTo { params["move_to"] = .string(moveTo) }
        return .init("closet/delete", params)
    }
    static func zoneCreate(type: String, name: String, color: [Int], copyFrom: String?) -> LaundryCommand {
        var params: [String: JSONValue] = ["zone_type": .string(type), "name": .string(name), "color": JSONValue(color)]
        if let copyFrom { params["copy_from"] = .string(copyFrom) }
        return .init("zone/create", params)
    }
    static func zoneUpdate(_ id: String, name: String?, color: [Int]?) -> LaundryCommand {
        var params: [String: JSONValue] = ["zone_id": .string(id)]
        if let name { params["name"] = .string(name) }
        if let color { params["color"] = JSONValue(color) }
        return .init("zone/update", params)
    }
    static func zoneRemove(_ id: String, moveTo: String?) -> LaundryCommand {
        var params: [String: JSONValue] = ["zone_id": .string(id)]
        if let moveTo { params["move_to"] = .string(moveTo) }
        return .init("zone/remove", params)
    }
    static func updateOwner(_ owner: String, workLabel: String) -> LaundryCommand {
        .init("owner/update", ["owner": .string(owner), "work_label": .string(workLabel)])
    }

    // Purchases
    static func suggestPurchases(owner: String?, washBin: String?) -> LaundryCommand {
        var params: [String: JSONValue] = [:]
        if let owner { params["owner"] = .string(owner) }
        if let washBin { params["wash_bin"] = .string(washBin) }
        return .init("purchases/suggest", params)
    }

    /// `units` (v0.2.6): how many of the card's units this garment takes; nil = all remaining.
    static func matchPurchase(card: String, garment: String, units: Int? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["card_id": .string(card), "garment_id": .string(garment)]
        if let units { params["units"] = .number(Double(units)) }
        return .init("purchases/match", params)
    }

    static func dismissPurchase(_ card: String, notClothing: Bool = false) -> LaundryCommand {
        .init("purchases/dismiss", ["card_id": .string(card), "not_clothing": .bool(notClothing)])
    }

    static func restorePurchase(_ card: String) -> LaundryCommand { .init("purchases/restore", ["card_id": .string(card)]) }
    static func uniformOffer(storeKey: String, accept: Bool) -> LaundryCommand {
        .init("purchases/uniform", ["store_key": .string(storeKey), "accept": .bool(accept)])
    }

    static let checkPurchases = LaundryCommand("purchases/check")
    static let retryUnreadable = LaundryCommand("purchases/retry_unreadable")

    // Purchase groups (v0.2.6, capability purchase_groups)
    /// 1…999 sets and locks the quantity; nil unlocks it and recounts from the history.
    static func setPurchaseQuantity(_ card: String, _ quantity: Int?) -> LaundryCommand {
        .init("purchases/set_quantity", ["card_id": .string(card), "quantity": quantity.map { .number(Double($0)) } ?? .null])
    }

    /// Move one purchase (a history line) to a new card. → `{card, new_card}`.
    static func splitPurchase(_ card: String, purchaseID: String) -> LaundryCommand {
        .init("purchases/split", ["card_id": .string(card), "purchase_id": .string(purchaseID)])
    }

    /// Merge two cards; the server keeps the fuller one.
    static func mergePurchases(_ card: String, _ other: String) -> LaundryCommand {
        .init("purchases/merge", ["card_id": .string(card), "other_id": .string(other)])
    }

    /// Hide the one-time cleanup line.
    static let cleanupSeen = LaundryCommand("purchases/cleanup_seen")

    // Purchase assignment (v0.2.6, capability purchase_assign)
    /// Assign cards to a household member (`nil` = unassigned).
    static func assignPurchases(_ cards: [String], owner: String?) -> LaundryCommand {
        .init("purchases/assign", ["card_ids": .array(cards.map { .string($0) }), "owner": JSONValue(owner)])
    }

    // Compatibility (v0.2.6)
    static func hello(apiVersions: [Int], build: Int?) -> LaundryCommand {
        var params: [String: JSONValue] = ["client_api_versions": .array(apiVersions.map { .number(Double($0)) })]
        if let build { params["client_build"] = .number(Double(build)) }
        return .init("hello", params)
    }
}

public enum PhotoSize: String, Codable, Sendable { case thumb, full }
