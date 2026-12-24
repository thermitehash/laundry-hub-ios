import Foundation
import LaundryAPI
import Store

/// v0.3.7 care suggestions and v0.3.8 settings, loads and the washer link.
/// Care confirmations go through the outbox (offline-safe, shown at once);
/// loads, plans and the washer need a connection and say so without one.
/// Nothing here ever starts a washer by itself: only "Start load", confirmed.
extension AppModel {
    // MARK: Care (0.3.7)

    /// "Darks · Hang rod" for a garment's current bin and dry type.
    func careLabel(_ garment: Garment) -> String {
        [store.zone(garment.washBin)?.name, store.zone(garment.dryType)?.name].compactMap { $0 }.joined(separator: " · ")
    }

    /// Yes (both, as suggested), or one field ("Right"), or with changes from the chips.
    func confirmCare(_ garment: Garment, washBin: String? = nil, dryType: String? = nil, fields: [CareField]? = nil) {
        let oneField = fields.map { $0.count == 1 } ?? false
        let fields = oneField && !permissions.hasCareFields ? nil : fields  // 0.3.7 confirms both at once
        perform(.careConfirm(garment.id, washBin: washBin, dryType: dryType, fields: fields), label: "care for \(garment.name)")
        let changed = (washBin != nil && washBin != garment.washBin) || (dryType != nil && dryType != garment.dryType)
        showToast(changed ? "Saved · Laundry Hub remembers this for similar garments" : "Care confirmed")
    }

    /// A phone tap into another bin answered the wash bin: say so, with Undo.
    /// 0.3.11 (`care_undo`): Undo is `care/undo_learned`, which puts the bin back and
    /// takes back the rule that tap taught. Older servers: re-confirm the previous bin.
    func announceCareAnswer(_ garment: Garment, eventID: String? = nil) {
        guard let previous = garment.v3.careSuggestion?.undoBin, previous != garment.washBin else { return }
        let bin = store.zone(garment.washBin)?.name ?? "that bin"
        let undoLearned = permissions.hasCareUndo
        showToast("Got it: \(garment.name) goes in \(bin) from now on.", seconds: 8, action: (label: "Undo", run: { [weak self] in
            guard let self else { return }
            if undoLearned {
                Task { await self.undoLearned(garment, eventID: eventID, previous: previous) }
            } else {
                self.perform(.careConfirm(garment.id, washBin: previous, fields: [.washBin]), label: "undo for \(garment.name)")
            }
        }))
    }

    func undoLearned(_ garment: Garment, eventID: String?, previous: String) async {
        guard let result = await call(.careUndoLearned(garment.id, eventID: eventID)) else { return }
        let back = store.zone(previous)?.name ?? "its bin"
        showToast(result["undone"]?.boolValue == false ? "Nothing to undo" : "Undone: \(garment.name) is back in \(back)")
    }

    /// The bulk screen: per-row choices and/or "Accept all suggestions".
    @discardableResult
    func bulkConfirmCare(items: [(garment: String, washBin: String?, dryType: String?)], acceptHigh: Bool) async -> CareBulkResult? {
        guard let result = await call(.careBulkConfirm(items: items, acceptHigh: acceptHigh)),
              let answer = try? result.decode(CareBulkResult.self) else { return nil }
        showToast(answer.rulesLearned > 0 ? "\(answer.done.count) confirmed · learned \(answer.rulesLearned)" : "\(answer.done.count) confirmed")
        return answer
    }

    /// Settings → Garments without an owner → Assign all (0.3.10).
    func assignAllUnowned(to owner: String) async {
        guard let result = await call(.assignUnowned(to: owner)) else { return }
        let count = result["updated"]?.intValue ?? 0
        showToast("\(count) garment\(count == 1 ? "" : "s") assigned to \(store.personName(owner))")
    }

    func deleteCareRule(_ rule: CareRule) async {
        if await call(.careRuleDelete(rule.id)) != nil { showToast("Rule deleted") }
    }

    /// "New garment from this" without the Add flow (0.3.7): the server suggests care.
    func newGarment(from card: PurchaseCard, care: CareChoice = .accept) async {
        guard let result = await call(.newGarmentFromCard(card.id, care: care), timeout: .seconds(90)),
              let garment = try? result.decode(Garment.self) else { return }
        let label = garment.v3.careSuggestion?.label ?? careLabel(garment)
        let suggested = garment.v3.careToConfirm ? " (suggested)" : ""
        showToast("\(garment.name) added · \(label)\(suggested)", seconds: 6, action: (label: "Change", run: { [weak self] in
            self?.router.reviewingPurchases = false
            self?.router.openGarment(garment.id)
        }))
    }

    // MARK: Settings (0.3.8)

    /// Saves only what changed; nothing changed, nothing sent.
    func saveZoneSettings(_ zone: Zone, _ changes: [String: JSONValue]) async -> Bool {
        guard !changes.isEmpty else { return true }
        guard await call(.zoneSettings(zone.id, changes)) != nil else { return false }
        showToast("Settings saved")
        return true
    }

    // MARK: Loads (0.3.8)

    func loadPlan(_ bin: String) async -> LoadPlan? {
        guard let result = await call(.loadPlan(bin)) else { return nil }
        return try? result.decode(LoadPlan.self)
    }

    /// "Start load": manual starts the timer; a linked washer gets the bin's
    /// settings (only while idle) and starts only if remote start is on.
    /// 0.3.11: the washer starts remotely only when an admin confirms (`confirmRemoteStart`).
    func startLoad(_ bin: String, name: String, confirmRemoteStart: Bool = false) async -> Bool {
        let remote = confirmRemoteStart && permissions.hasRemoteStartAdmin
        guard await call(.loadStart(bin, confirmRemoteStart: remote)) != nil else { return false }
        showToast("\(name): load started")
        notifications.replanSoon()
        return true
    }

    func loadDone(_ step: String) async {
        guard await call(.loadDone(step)) != nil else { return }
        showToast(step == "wash" ? "Take out the air-dry garments" : "Load done")
        notifications.replanSoon()
    }

    func cancelLoad() async {
        _ = await call(.loadCancel)
        notifications.replanSoon()
    }

    /// 0.3.9: "Pause washer" / "Resume", using the washer's own operating option.
    /// Offered only while the server says `can_pause` / `can_resume`; never automatic.
    func pauseLoad(resume: Bool) async {
        if await call(.loadPause(resume: resume)) != nil {
            showToast(resume ? "Washer resumed" : "Washer paused")
            try? await engine?.fullRead()  // can_pause / can_resume only come with `data`
        }
    }

    /// 0.3.14: "Done, I set it": drying was set on the washer by hand; the
    /// answer's load has `dry.hand_done` and the banner goes.
    func markDrySetByHand() async {
        if await call(.loadDrySet) != nil { showToast("Drying set") }
    }

    // MARK: The washer link (0.3.8, admin)

    func washerDevices() async -> [WasherDevice] {
        await washerSearch()?.devices ?? []
    }

    /// Find washer (0.3.13: candidates best first, `others`, or `reason`). Older
    /// servers list every device under `devices`.
    func washerSearch() async -> WasherSearch? {
        guard let result = await call(.washerDevices) else { return nil }
        return try? result.decode(WasherSearch.self)
    }

    /// 0.3.12: live power sensors (SPAN first, then likely washer meters).
    func powerCandidates() async -> [PowerCandidate] {
        guard permissions.hasPowerCandidates, let result = await call(.washerPowerCandidates) else { return [] }
        return (try? result["sensors"]?.decode([PowerCandidate].self)) ?? []
    }

    /// Link a washer from Find washer or Re-detect. Roles stay behind the Roles button.
    @discardableResult
    func linkWasher(_ device: WasherDevice) async -> Bool {
        guard let result = await call(.washerConfig(["device_id": .string(device.id), "mode": .string("device")])) else { return false }
        let config = try? result.decode(WasherConfig.self)
        showToast("Linked \(config?.deviceName ?? device.name ?? "the washer") (\(config?.profileName ?? "Generic"))")
        try? await engine?.fullRead()
        return true
    }

    func useManualMode() async {
        if await configureWasher(["mode": .string("manual")], toast: "Using Manual mode") { try? await engine?.fullRead() }
    }

    func detectWasher(_ device: String) async -> WasherDetect? {
        guard let result = await call(.washerDetect(device)) else { return nil }
        return try? result.decode(WasherDetect.self)
    }

    @discardableResult
    func configureWasher(_ changes: [String: JSONValue], toast: String = "Washer saved") async -> Bool {
        guard await call(.washerConfig(changes)) != nil else { return false }
        showToast(toast)
        return true
    }

}
