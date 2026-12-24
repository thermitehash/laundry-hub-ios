import Foundation

/// v0.3.7 care suggestions and v0.3.8 settings, washer and loads (docs/app-api.md).
public extension LaundryCommand {
    // MARK: Care (0.3.7 care_suggest, 0.3.8 care_fields)

    /// Confirm care as suggested, or with changes (which teach a care rule).
    /// `fields` confirms only one of them (0.3.8); nil = both.
    static func careConfirm(_ garment: String, washBin: String? = nil, dryType: String? = nil,
                            fields: [CareField]? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment)]
        if let washBin { params["wash_bin"] = .string(washBin) }
        if let dryType { params["dry_type"] = .string(dryType) }
        if let fields, !fields.isEmpty, fields.count < CareField.allCases.count {
            params["fields"] = .array(fields.map { .string($0.rawValue) })
        }
        return .init("care/confirm", params)
    }

    /// The "Care to confirm" screen: per-row choices and/or every sure suggestion.
    static func careBulkConfirm(items: [(garment: String, washBin: String?, dryType: String?)] = [],
                                acceptHigh: Bool = false, owner: String? = nil) -> LaundryCommand {
        var params: [String: JSONValue] = [:]
        if !items.isEmpty {
            params["items"] = .array(items.map { item in
                var row: [String: JSONValue] = ["garment_id": .string(item.garment)]
                if let bin = item.washBin { row["wash_bin"] = .string(bin) }
                if let dry = item.dryType { row["dry_type"] = .string(dry) }
                return .object(row)
            })
        }
        if acceptHigh { params["accept_high"] = .bool(true) }
        if let owner { params["owner"] = .string(owner) }
        return .init("care/bulk_confirm", params)
    }

    /// A new suggestion (the garment goes to "to confirm").
    static func careSuggest(_ garment: String) -> LaundryCommand { .init("care/suggest", ["garment_id": .string(garment)]) }
    static var careRules: LaundryCommand { .init("care/rules") }
    /// v0.3.10 (admin): every active garment without an owner goes to one person → `{updated}`.
    static func assignUnowned(to owner: String) -> LaundryCommand { .init("garment/assign_unowned", ["owner": .string(owner)]) }
    static func careRuleDelete(_ id: String) -> LaundryCommand { .init("care/rule_delete", ["rule_id": .string(id)]) }

    /// "New garment from this" straight from a purchase card (no bin needed since 0.3.7).
    static func newGarmentFromCard(_ card: String, care: CareChoice = .accept) -> LaundryCommand {
        .init("purchases/new_garment", ["card_id": .string(card), "care": care.json])
    }

    // MARK: Settings (0.3.8 wash_settings)

    /// A wash bin's washer settings or a dry type's dryer settings. Only what changes;
    /// `null` goes back to the default.
    static func zoneSettings(_ zone: String, _ settings: [String: JSONValue]) -> LaundryCommand {
        .init("zone/settings", ["zone_id": .string(zone), "settings": .object(settings)])
    }

    // MARK: The washer link (0.3.8 washer_link, admin)

    static var washerDevices: LaundryCommand { .init("washer/devices") }
    static func washerDetect(_ device: String) -> LaundryCommand { .init("washer/detect", ["device_id": .string(device)]) }
    /// No changes = read. `roles` merges (`null` clears one role).
    static func washerConfig(_ changes: [String: JSONValue] = [:]) -> LaundryCommand { .init("washer/config", changes) }
    /// 0.3.12 (admin): live power sensors for the picker, SPAN first.
    static var washerPowerCandidates: LaundryCommand { .init("washer/power_candidates") }
    /// 0.3.11 (own): undo a phone tap's learned wash bin; the rule it taught goes too.
    static func careUndoLearned(_ garment: String, eventID: String?) -> LaundryCommand {
        var params: [String: JSONValue] = ["garment_id": .string(garment)]
        if let eventID { params["event_id"] = .string(eventID) }
        return .init("care/undo_learned", params)
    }

    // MARK: Loads (0.3.8 loads)

    static func loadPlan(_ bin: String) -> LaundryCommand { .init("load/plan", ["wash_bin": .string(bin)]) }
    /// 0.3.11: the washer starts remotely only for an admin who sends `confirm_remote_start`.
    static func loadStart(_ bin: String, confirmRemoteStart: Bool = false) -> LaundryCommand {
        var params: [String: JSONValue] = ["wash_bin": .string(bin)]
        if confirmRemoteStart { params["confirm_remote_start"] = true }
        return .init("load/start", params)
    }
    /// `wash` = the wash phase is over (take out the air-dry garments); `all` = done.
    static func loadDone(_ step: String) -> LaundryCommand { .init("load/done", ["step": .string(step)]) }
    static var loadCancel: LaundryCommand { .init("load/cancel") }
    /// v0.3.14: "Done, I set it" (drying set on the washer by hand).
    static var loadDrySet: LaundryCommand { .init("load/dry_set") }
    /// v0.3.15: the caller's own active garments, optionally in one flow step (or `untracked`).
    static func garmentList(state: String? = nil) -> LaundryCommand {
        .init("garment/list", state.map { ["state": .string($0)] } ?? [:])
    }
    /// 0.3.9 (`washer_pause`): pause the linked washer, or resume it. `cant_pause`.
    static func loadPause(resume: Bool = false) -> LaundryCommand {
        .init("load/pause", resume ? ["resume": true] : [:])
    }
}
