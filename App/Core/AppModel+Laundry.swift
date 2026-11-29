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
    func announceCareAnswer(_ garment: Garment) {
        guard let previous = garment.v3.careSuggestion?.undoBin, previous != garment.washBin else { return }
        let bin = store.zone(garment.washBin)?.name ?? "that bin"
        showToast("Got it: \(garment.name) goes in \(bin) from now on.", seconds: 8, action: (label: "Undo", run: { [weak self] in
            self?.perform(.careConfirm(garment.id, washBin: previous, fields: [.washBin]), label: "undo for \(garment.name)")
        }))
    }

    /// The bulk screen: per-row choices and/or "Accept all suggestions".
    @discardableResult
    func bulkConfirmCare(items: [(garment: String, washBin: String?, dryType: String?)], acceptHigh: Bool) async -> CareBulkResult? {
        guard let result = await call(.careBulkConfirm(items: items, acceptHigh: acceptHigh)),
              let answer = try? result.decode(CareBulkResult.self) else { return nil }
        showToast(answer.rulesLearned > 0 ? "\(answer.done.count) confirmed · learned \(answer.rulesLearned)" : "\(answer.done.count) confirmed")
        return answer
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
    func startLoad(_ bin: String, name: String) async -> Bool {
        guard await call(.loadStart(bin)) != nil else { return false }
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

    // MARK: The washer link (0.3.8, admin)

    func washerDevices() async -> [WasherDevice] {
        guard let result = await call(.washerDevices) else { return [] }
        return (try? result["devices"]?.decode([WasherDevice].self)) ?? []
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

    /// 0.3.9 Re-detect after the fallback: link a washer that's available now
    /// (a new `device_id` fills the roles from detection) or follow a power sensor.
    /// Either clears the fallback on the server.
    func relinkWasher(_ device: WasherDevice) async {
        if await configureWasher(["device_id": .string(device.id), "mode": .string("device")],
                                 toast: "Linked \(device.name ?? "the washer")") {
            try? await engine?.fullRead()
        }
    }

    func usePowerSensor(_ sensor: WasherRedetect.PowerSensor) async {
        if await configureWasher(["mode": .string("power"), "power_entity": .string(sensor.entityID)],
                                 toast: "Following \(sensor.name)") {
            try? await engine?.fullRead()
        }
    }
}
