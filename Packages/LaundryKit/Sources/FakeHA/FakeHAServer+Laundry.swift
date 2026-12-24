import Foundation
import LaundryAPI

/// v0.3.7 care suggestions and v0.3.8 washer settings, the washer link and loads,
/// following the server's care.py and laundry.py, plus v0.3.9's pause/resume, the
/// washer-gone fallback and "Clean (to put away)".
extension FakeHAServer {
    // MARK: Test hooks

    /// A garment whose care is still a suggestion (as `purchases/new_garment` with "later").
    public func markCareToConfirm(_ id: String, washBin: String? = nil, dryType: String? = nil, confidence: Double = 0.6,
                                  source: String = "local", reasons: [String] = []) {
        guard var g = garments[id] else { return }
        if let washBin { g.washBin = washBin }
        if let dryType { g.dryType = dryType }
        g.v3.careStatus = "to_confirm"
        g.v3.careSuggestion = CareSuggestion(washBin: g.washBin, dryType: g.dryType, confidence: confidence, source: source,
                                             reasons: reasons, label: careLabel(g.washBin, g.dryType))
        g.v3.careConfirmed = .none
        garments[id] = bump(g)
        broadcastChanged()
    }

    public func seedCareRule(_ rule: FakeCareRule) { careRules.append(rule) }
    public func setWasherDevices(_ devices: [FakeWasherDevice]) { washerDevices = devices }
    public func setWasher(_ change: @Sendable (inout WasherConfig) -> Void) {
        change(&washer)
        broadcastChanged()
    }

    /// The linked washer reports its machine state (device mode).
    public func setMachineStatus(_ status: WasherStatus, remoteControl: Bool? = nil) {
        washer.status = status
        if let remoteControl { washerRemoteControl = remoteControl }
        if status.running != true { washerPaused = false }
        broadcastChanged()
    }

    /// v0.3.9: every washer entity was unavailable for 10 minutes (laundry.py
    /// `_fall_back`): Manual mode, a running device load continues on the timer.
    public func washerDisappeared() {
        guard washer.mode == "device", washer.fallback == nil else { return }
        washer.fallback = WasherFallback(since: HADate.string(clock()), previousMode: washer.mode,
                                         deviceName: washer.deviceName, deviceID: washer.deviceID)
        washer.mode = "manual"
        washer.status = nil
        washerPaused = false
        if var record = loadRecord, record.phase != "done", record.mode == "device" {
            record.mode = "manual"
            loadRecord = record
        }
        broadcastChanged()
    }

    var isV039: Bool {
        [Capability.washerPause, Capability.washerFallback, Capability.cleanToPutAway, Capability.tryonAssign]
            .contains(where: capabilities.contains)
    }

    /// laundry.py `can_pause` / `can_resume`: linked, not status-only, not fallen
    /// back, remote control on, running (or paused).
    var washerControllable: Bool {
        capabilities.contains(Capability.washerPause) && washer.mode == "device" && washer.deviceID != nil
            && !washer.statusOnly && washer.fallback == nil && washerRemoteControl
    }
    var canPauseWasher: Bool { washerControllable && washer.status?.running == true && !washerPaused }
    /// 0.3.14: resuming is a remote start, so only while remote start is allowed.
    var canResumeWasher: Bool { washerControllable && washerPaused && (!atLeast("0.3.14") || remoteStartOn) }
    var remoteStartOn: Bool {
        washer.remoteStart && washer.mode == "device" && !washer.statusOnly && washer.fallback == nil
    }

    /// laundry.py `_candidates`: other washers and power sensors (never the old one).
    var redetectView: WasherRedetect {
        let old = washer.fallback?.deviceID
        return WasherRedetect(devices: washerDevices.map(\.device).filter { $0.id != old }, powerSensors: powerSensors)
    }

    /// `sensor.laundry_hub_clean_to_put_away` as HA's state object.
    var cleanSensorState: JSONValue {
        let clean = garments.values.filter { $0.isActive && $0.state == GarmentState.putAway.rawValue && $0.location == Station.laundry }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
        var people: [String: JSONValue] = [:]
        for g in clean { if let owner = g.owner { people[owner] = .number((people[owner]?.doubleValue ?? 0) + 1) } }
        return ["entity_id": .string(CleanSensorReading.entityID), "state": .string(String(clean.count)),
                "attributes": ["garments": .array(clean.prefix(20).map { .string($0.name) }), "by_person": .object(people),
                               "truncated": .bool(clean.count > 20)]]
    }

    public var currentLoad: Load? { loadRecord.map(loadView) }

    // MARK: Care

    func careLabel(_ bin: String?, _ dry: String?) -> String {
        [bin, dry].compactMap { $0.flatMap { zones[$0]?.name } }.joined(separator: " · ")
    }

    /// The colour / material / kind a rule is keyed on.
    func careKey(_ g: Garment) -> FakeCareRule.Key {
        let d = g.description
        return .init(color: d?.colors?.first?.name.lowercased(), material: d?.material?.first?.lowercased(),
                     kind: d?.type?.lowercased())
    }

    func bins(_ type: String) -> [Zone] { zones.values.filter { $0.type == type }.sorted { $0.order < $1.order } }

    /// A learned rule first, then a guess from colour words, delicate materials and care text.
    func suggestCare(_ g: Garment, text: String = "") -> CareSuggestion {
        let key = careKey(g)
        if let rule = careRules.last(where: { $0.key == key }) {
            let bin = rule.washBin ?? g.washBin, dry = rule.dryType ?? g.dryType
            return CareSuggestion(washBin: bin, dryType: dry, confidence: 0.9, source: "rule", reasons: ["your care rule"],
                                  label: careLabel(bin, dry))
        }
        let words = ([g.name, key.color ?? "", key.material ?? "", g.v3.care ?? "", text].joined(separator: " ")).lowercased()
        let washBins = bins(ZoneType.washBin), dries = bins(ZoneType.dryType)
        func bin(_ word: String) -> Zone? { washBins.first { $0.name.lowercased().contains(word) } }
        func dry(_ word: String) -> Zone? { dries.first { $0.name.lowercased().contains(word) } }
        var reasons: [String] = []
        var confidence = 0.5
        var washBin = washBins.first?.id
        if words.contains("red") || words.contains("burgundy"), let z = bin("red") {
            washBin = z.id; reasons.append(key.color ?? "red"); confidence = 0.8
        } else if ["navy", "black", "dark", "charcoal"].contains(where: words.contains), let z = bin("dark") {
            washBin = z.id; reasons.append(key.color ?? "dark"); confidence = 0.8
        } else if ["white", "cream", "ivory"].contains(where: words.contains), let z = bin("white") ?? bin("light") {
            washBin = z.id; reasons.append(key.color ?? "white"); confidence = 0.8
        } else if let z = bin("color") ?? bin("colour") {
            washBin = z.id
        }
        var dryType = dries.first?.id
        if ["wool", "cashmere", "silk", "dry flat", "lay flat"].contains(where: words.contains), let z = dry("flat") {
            dryType = z.id; reasons.append(key.material ?? "care label"); confidence = min(confidence, 0.7)
            if ["silk", "lace"].contains(where: words.contains), let d = bin("delicate") { washBin = d.id }
        } else if ["linen", "rayon", "hang", "line dry", "blouse", "shirt"].contains(where: words.contains), let z = dry("hang") {
            dryType = z.id; reasons.append("care label")
        }
        return CareSuggestion(washBin: washBin, dryType: dryType, confidence: confidence, source: "local",
                              reasons: reasons, label: careLabel(washBin, dryType))
    }

    /// Put a suggestion on a garment: confirmed only when accepted and sure.
    func applyCare(_ g: inout Garment, _ s: CareSuggestion, accept: Bool) {
        if let bin = s.washBin { g.washBin = bin }
        if let dry = s.dryType { g.dryType = dry }
        g.v3.careSuggestion = s
        let sure = accept && s.isSure
        g.v3.careStatus = sure ? "confirmed" : "to_confirm"
        g.v3.careConfirmed = sure ? CareConfirmed() : .none
    }

    @discardableResult
    func confirmCare(_ g: inout Garment, washBin: String?, dryType: String?, fields: [String]?, learn: Bool = true) throws -> FakeCareRule? {
        let chosen = fields ?? ["wash_bin", "dry_type"]
        let before = (g.washBin, g.dryType)
        if let washBin, chosen.contains("wash_bin") {
            guard zones[washBin]?.type == ZoneType.washBin else { throw Failure(code: "unknown_zone", message: "Unknown wash bin") }
            g.washBin = washBin
        }
        if let dryType, chosen.contains("dry_type") {
            guard zones[dryType]?.type == ZoneType.dryType else { throw Failure(code: "unknown_zone", message: "Unknown dry type") }
            g.dryType = dryType
        }
        let s = g.v3.careSuggestion
        let binChanged = chosen.contains("wash_bin") && g.washBin != (s?.washBin ?? before.0)
        let dryChanged = chosen.contains("dry_type") && g.dryType != (s?.dryType ?? before.1)
        var rule: FakeCareRule?
        if learn, binChanged || dryChanged {
            let key = careKey(g)
            if let index = careRules.firstIndex(where: { $0.key == key }) {
                if binChanged { careRules[index].washBin = g.washBin }
                if dryChanged { careRules[index].dryType = g.dryType }
                careRules[index].uses += 1
                rule = careRules[index]
            } else {
                idCounterV3 += 1
                let new = FakeCareRule(id: "rule\(idCounterV3)", key: key, washBin: binChanged ? g.washBin : nil,
                                       dryType: dryChanged ? g.dryType : nil, example: g.name)
                careRules.append(new)
                rule = new
            }
        }
        var done = g.v3.careDone
        if chosen.contains("wash_bin") { done.washBin = true }
        if chosen.contains("dry_type") { done.dryType = true }
        g.v3.careConfirmed = done
        g.v3.careStatus = done.all ? "confirmed" : "to_confirm"
        return rule
    }

    func ruleView(_ rule: FakeCareRule) -> CareRule {
        let left = [rule.key.color, rule.key.material, rule.key.kind].compactMap { $0 }.joined(separator: " ")
        return CareRule(id: rule.id, washBin: rule.washBin, dryType: rule.dryType, uses: rule.uses, example: rule.example,
                        text: "\(left.isEmpty ? "anything" : left) → \(careLabel(rule.washBin, rule.dryType))")
    }

    var careRulesView: [CareRule] { careRules.map(ruleView) }

    /// A phone tap into another bin answers the wash bin only (learned; Undo puts it back).
    func carePhoneTap(_ g: inout Garment, chosenBin: String?, previousBin: String) {
        guard g.v3.careToConfirm, g.v3.careSuggestion?.asked != true else { return }
        if let chosenBin, chosenBin != previousBin {
            g.washBin = previousBin
            let before = careRules.first { $0.key == careKey(g) }
            let rule = try? confirmCare(&g, washBin: chosenBin, dryType: nil, fields: ["wash_bin"])
            g.v3.careSuggestion?.undoBin = previousBin
            if capabilities.contains(Capability.careUndo) {
                idCounterV3 += 1
                let event = CareLearned(eventID: "ev\(idCounterV3)", previousBin: previousBin, washBin: chosenBin, ruleID: rule?.id)
                learnedTaps[event.eventID] = (g.id, before, rule?.id, previousBin)
                g.v3.careSuggestion?.learned = event
                lastLearned = event
            }
        }
        g.v3.careSuggestion?.asked = true
    }

    /// v0.3.11 `care/undo_learned`: the bin comes back, unconfirmed; the rule the tap
    /// taught goes (or back as it was). Its own function: the big switch's frame
    /// would overflow the fake's task stack.
    @inline(never)
    func undoLearned(_ p: [String: JSONValue], user: User) throws -> JSONValue {
        try requireCapability(Capability.careUndo)
        var g = try writableGarment(p, user)
        let wanted = p["event_id"]?.stringValue
        guard let event = g.v3.careSuggestion?.learned, let record = learnedTaps[event.eventID] else {
            if wanted != nil { throw Failure(code: "unknown_event", message: "That tap can't be undone") }
            return ["undone": false, "garment": try JSONValue.from(view(g))]
        }
        if let wanted, wanted != event.eventID { throw Failure(code: "unknown_event", message: "That tap can't be undone") }
        g.washBin = record.previousBin
        var done = g.v3.careDone
        done.washBin = false
        g.v3.careConfirmed = done
        g.v3.careStatus = "to_confirm"
        g.v3.careSuggestion?.learned = nil
        g.v3.careSuggestion?.undoBin = nil
        if let id = record.ruleID, let index = careRules.firstIndex(where: { $0.id == id }) {
            if let before = record.before { careRules[index] = before } else { careRules.remove(at: index) }
        }
        learnedTaps[event.eventID] = nil
        let saved = bump(g)
        garments[saved.id] = saved
        broadcastChanged()
        return ["undone": true, "garment": try JSONValue.from(view(saved))]
    }

    func laundryCare(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        case "purchases/new_garment":
            guard let cardID = p["card_id"]?.stringValue, var card = cards[cardID] else {
                throw Failure(code: "not_found", message: "Card not found")
            }
            if user.role == .member, card.owner != user.owner || card.owner == nil {
                throw Failure(code: "unauthorized", message: "Unauthorized")
            }
            // v0.3.16: the review's owner (admins: anyone or null; members: themselves),
            // size and confirmed fields. Left out, the card's owner as before.
            var owner = card.owner ?? user.owner
            if let chosen = p["owner"], capabilities.contains(Capability.purchasePrefill) {
                let person = chosen.stringValue
                if let person, !meta.persons.contains(where: { $0.entityID == person }) {
                    throw Failure(code: "invalid_format", message: "Unknown person")
                }
                if user.role == .member, person != user.owner {
                    throw Failure(code: "unauthorized", message: "You can only add a garment for yourself")
                }
                owner = person
            }
            idCounter += 1
            var g = Garment(id: "G-card-\(idCounter)", uids: [], name: card.name, owner: owner,
                            washBin: bins(ZoneType.washBin).first?.id ?? "", dryType: bins(ZoneType.dryType).first?.id ?? "",
                            state: GarmentState.putAway.rawValue, created: HADate.string(clock()))
            g.brand = card.brand
            if let color = card.color {
                var description = GarmentDescription()
                description.colors = [NamedColor(name: color, hex: Taxonomy.colorHex(color))]
                g.description = description
            }
            g.purchase = PurchaseInfo(store: card.store, price: card.unitPrice, currency: card.currency,
                                      productURL: card.productURL, orderRef: card.orderRef, source: "email")
            if capabilities.contains(Capability.purchasePrefill) {
                if let size = p["size"]?.stringValue?.trimmingCharacters(in: .whitespaces), !size.isEmpty {
                    g.size = Self.normalizeSize(size)
                }
                if case .object(let fields)? = p["fields"] { applyReviewFields(&g, fields) }
            }
            // v0.3.18: the pickers' values; with `review.size` the plain size is ignored.
            if let review = p["review"], review != .null, capabilities.contains(Capability.structuredReview) {
                try applyReview(&g, review)
            }
            if capabilities.contains(Capability.careSuggest) {
                let suggestion = suggestCare(g, text: [card.name, g.v3.care ?? ""].joined(separator: " "))
                switch p["care"] {
                case .object(let choice)?:
                    applyCare(&g, suggestion, accept: false)
                    try confirmCare(&g, washBin: choice["wash_bin"]?.stringValue, dryType: choice["dry_type"]?.stringValue, fields: nil)
                case .string("later")?: applyCare(&g, suggestion, accept: false)
                default: applyCare(&g, suggestion, accept: true)
                }
            }
            g = bump(g)
            garments[g.id] = g
            // Each call adds one garment and matches one unit; a ×N card waits until all are matched.
            card.matches.append(PurchaseMatch(garmentID: g.id, units: 1))
            card.garmentID = card.matches.first?.garmentID
            card.remaining = max(0, card.units - card.matchedUnits - card.dismissedUnits)
            if card.remaining == 0 {
                card.status = "matched"
                card.statusChanged = HADate.string(clock())
            }
            cards[cardID] = bump(card)
            broadcastChanged()
            return try JSONValue.from(view(g))
        case "purchases/review_values":
            try requireCapability(Capability.purchasePrefill)
            guard let cardID = p["card_id"]?.stringValue, let card = cards[cardID] else {
                throw Failure(code: "not_found", message: "Card not found")
            }
            if user.role == .member, card.owner != user.owner || card.owner == nil {
                throw Failure(code: "unauthorized", message: "Unauthorized")
            }
            // Members always get their own.
            let owner = user.role == .member ? user.owner : (p["owner"].map { $0.stringValue } ?? card.owner)
            return ["card_id": .string(card.id), "owner": owner.map(JSONValue.string) ?? .null,
                    "fields": try JSONValue.from(reviewFields(card, owner: owner))]
        case "care/confirm":
            try requireCapability(Capability.careSuggest)
            var g = try writableGarment(p, user)
            let rule = try confirmCare(&g, washBin: p["wash_bin"]?.stringValue, dryType: p["dry_type"]?.stringValue,
                                       fields: p["fields"]?.arrayValue?.compactMap(\.stringValue))
            g = bump(g)
            garments[g.id] = g
            broadcastChanged()
            return ["garment": try JSONValue.from(view(g)), "rule": try rule.map { try JSONValue.from(ruleView($0)) } ?? .null]
        case "care/bulk_confirm":
            try requireCapability(Capability.careSuggest)
            var done: [JSONValue] = []
            var learned = 0
            for item in p["items"]?.arrayValue ?? [] {
                guard let id = item["garment_id"]?.stringValue, var g = garments[id] else { continue }
                guard canSee(g, user) else { throw Failure(code: "unauthorized", message: "You can only change your own garments") }
                if try confirmCare(&g, washBin: item["wash_bin"]?.stringValue, dryType: item["dry_type"]?.stringValue, fields: nil) != nil {
                    learned += 1
                }
                garments[id] = bump(g)
                done.append(.string(id))
            }
            if p["accept_high"]?.boolValue == true {
                let owner = user.role == .member ? user.owner : p["owner"]?.stringValue
                for var g in garments.values where g.v3.careToConfirm && g.isActive && (owner == nil || g.owner == owner)
                    && g.v3.careSuggestion?.isSure == true {
                    try confirmCare(&g, washBin: nil, dryType: nil, fields: nil, learn: false)
                    garments[g.id] = bump(g)
                    done.append(.string(g.id))
                }
            }
            broadcastChanged()
            let remaining = garments.values.filter { $0.v3.careToConfirm && $0.isActive && canSee($0, user) }.sorted { $0.id < $1.id }
            return ["done": .array(done), "rules_learned": .number(Double(learned)),
                    "to_confirm": try JSONValue.from(remaining.map(view))]
        case "care/suggest":
            try requireCapability(Capability.careSuggest)
            var g = try writableGarment(p, user)
            applyCare(&g, suggestCare(g), accept: false)
            g = bump(g)
            garments[g.id] = g
            broadcastChanged()
            return ["garment": try JSONValue.from(view(g))]
        case "care/undo_learned":
            return try undoLearned(p, user: user)
        case "care/rules":
            try requireCapability(Capability.careSuggest)
            return ["rules": try JSONValue.from(careRulesView)]
        case "garment/assign_unowned":
            // hub.py `assign_unowned`.
            try requireCapability(Capability.assignUnowned)
            try requireAdmin(user)
            guard let owner = p["owner"]?.stringValue, meta.persons.contains(where: { $0.entityID == owner }) else {
                throw Failure(code: "invalid_owner", message: "Choose a person")
            }
            let unowned = garments.values.filter { $0.owner == nil && $0.isActive }
            for var g in unowned {
                g.owner = owner
                garments[g.id] = bump(g)
            }
            if !unowned.isEmpty { broadcastChanged() }
            return ["updated": .number(Double(unowned.count))]
        case "care/rule_delete":
            try requireCapability(Capability.careSuggest)
            try requireAdmin(user)
            guard let id = p["rule_id"]?.stringValue, careRules.contains(where: { $0.id == id }) else {
                throw Failure(code: "unknown_rule", message: "That care rule no longer exists")
            }
            careRules.removeAll { $0.id == id }
            broadcastChanged()
            return ["rules": try JSONValue.from(careRulesView)]
        default:
            return nil
        }
    }

    // MARK: Settings (laundry.py defaults)

    static func washDefaults(_ name: String) -> WashSettings {
        let n = name.lowercased()
        var s = WashSettings()
        if ["delicate", "hand", "gentle", "wool", "lingerie"].contains(where: n.contains) {
            s.cycle = "Delicates"; s.spin = "low"; s.soil = "light"; s.detergent = "less"; s.cycleMinutes = 45; s.notes = "Mesh bag; inside out"
        } else if ["towel", "bedding", "sheet", "linen"].contains(where: n.contains) {
            s.cycle = "Bedding"; s.waterTemperature = "hot"; s.spin = "extra_high"; s.extraRinse = true; s.cycleMinutes = 75
        } else if n.contains("red") {
            s.spin = "medium"; s.notes = "Wash with like colors; new reds alone the first few times"
        } else if ["white", "light"].contains(where: n.contains) {
            s.waterTemperature = "warm"; s.softener = "standard"; s.cycleMinutes = 65; s.notes = "Bleach compartment only for whites"
        } else if ["dark", "black"].contains(where: n.contains) {
            s.spin = "medium"; s.notes = "Inside out; wash with like colors"
        } else if ["color", "colour", "bright"].contains(where: n.contains) {
            s.spin = "medium"; s.notes = "Wash with like colors"
        }
        return s
    }

    static func dryDefaults(_ name: String) -> DrySettings {
        let n = name.lowercased()
        if n.contains("flat") {
            var s = DrySettings(method: "flat"); s.instructions = "Lay flat on a towel or rack; reshape while damp"; return s
        }
        if n.contains("drip") { var s = DrySettings(method: "drip"); s.instructions = "Drip-dry on a hanger over the tub"; return s }
        if ["hang", "line", "rod", "rack", "air"].contains(where: n.contains) {
            var s = DrySettings(method: "hang"); s.instructions = "Hang on a hanger; straighten seams and collar"; return s
        }
        var s = DrySettings(method: "machine")
        if ["delicate", "low"].contains(where: n.contains) {
            s.cycle = "Delicates"; s.heat = "low"; s.dryness = "less"; s.minutes = 40
        } else {
            s.cycle = "Normal"; s.heat = "medium"; s.dryness = "normal"; s.minutes = 60
        }
        return s
    }

    static func washSummary(_ s: WashSettings) -> String {
        func cap(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
        var parts = [s.cycle.isEmpty ? "Normal" : s.cycle, cap(s.waterTemperature.replacingOccurrences(of: "_", with: " ")),
                     cap("\(s.spin.replacingOccurrences(of: "_", with: " ")) spin")]
        if s.soil != "normal" { parts.append(cap("\(s.soil.replacingOccurrences(of: "_", with: " ")) soil")) }
        parts.append("Detergent \(s.detergent)")
        if s.softener != "none" { parts.append("Softener/bleach \(s.softener)") }
        if s.bubbleSoak { parts.append("Bubble soak") }
        if s.extraRinse { parts.append("Extra rinse") }
        if s.wrinklePrevent { parts.append("Wrinkle prevent") }
        return parts.joined(separator: " · ")
    }

    static let heatLabel = ["none": "No heat", "low": "Low", "medium": "Medium", "high": "High"]
    static let drynessLabel = ["damp": "Damp dry", "less": "Less dry", "normal": "Normal dry", "more": "More dry", "very": "Very dry"]

    static func drySummary(_ s: DrySettings) -> String {
        guard s.isMachine else { return s.instructions.isEmpty ? WashScale.methodWord(s.method).capitalized : s.instructions }
        var bits = [heatLabel[s.heat ?? ""] ?? "", drynessLabel[s.dryness ?? ""] ?? ""]
        if let m = s.minutes { bits.append("\(m) min") }
        return bits.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// v0.3.12: dry summaries join with " · ", like the bins.
    func drySummaryView(_ s: DrySettings) -> String {
        let text = Self.drySummary(s)
        return capabilities.contains(Capability.powerCandidates) ? text.replacingOccurrences(of: ", ", with: " · ") : text
    }

    func washSettings(_ id: String) -> WashSettings {
        let base = Self.washDefaults(zones[id]?.name ?? "")
        guard let stored = zoneSettings[id], !stored.isEmpty,
              var json = try? JSONValue.from(base).objectValue else { return base }
        for (k, v) in stored { json[k] = v }
        return (try? JSONValue.object(json).decode(WashSettings.self)) ?? base
    }

    func drySettings(_ id: String?) -> DrySettings {
        guard let id, let zone = zones[id] else { return Self.dryDefaults("hang") }
        let base = Self.dryDefaults(zone.name)
        guard let stored = zoneSettings[id], !stored.isEmpty,
              var json = try? JSONValue.from(base).objectValue else { return base }
        for (k, v) in stored { json[k] = v }
        return (try? JSONValue.object(json).decode(DrySettings.self)) ?? base
    }

    /// Zones as the server shows them: with `settings` and `summary` (0.3.8).
    func zoneView(_ z: Zone) -> Zone {
        guard capabilities.contains(Capability.washSettings) else { return z }
        var z = z
        if z.type == ZoneType.washBin {
            let s = washSettings(z.id)
            z.settings = try? JSONValue.from(s)
            z.summary = Self.washSummary(s)
        } else {
            let s = drySettings(z.id)
            z.settings = try? JSONValue.from(s)
            z.summary = drySummaryView(s)
        }
        return z
    }

    static let washFields: [String: [String]?] = [
        "cycle": nil, "water_temperature": WashScale.temperature.map(\.value), "spin": WashScale.spin.map(\.value),
        "soil": WashScale.soil.map(\.value), "detergent": WashScale.amount.map(\.value), "softener": WashScale.amount.map(\.value),
        "bubble_soak": nil, "extra_rinse": nil, "wrinkle_prevent": nil, "cycle_minutes": nil, "notes": nil,
    ]
    static let dryFields: [String: [String]?] = [
        "method": WashScale.method.map(\.value), "cycle": nil, "heat": WashScale.heat.map(\.value),
        "dryness": WashScale.dryness.map(\.value), "minutes": nil, "instructions": nil,
    ]

    // MARK: Plans and loads

    func ref(_ g: Garment) -> LoadRef {
        // v0.3.9: suggested while any of its care is unconfirmed (it was the dry type only).
        LoadRef(id: g.id, name: g.name, owner: g.owner, dryType: g.dryType, photo: g.photos.first,
                photoURL: g.photos.first.map { signed(thumbName($0)) },
                suggested: isV039 ? !(g.v3.careDone.washBin && g.v3.careDone.dryType) : !g.v3.careDone.dryType)
    }

    func plan(_ binID: String) throws -> LoadPlan {
        guard let zone = zones[binID], zone.type == ZoneType.washBin else {
            throw Failure(code: "unknown_zone", message: "Unknown wash bin")
        }
        let items = garments.values.filter { $0.state == GarmentState.inWash.rawValue && $0.washBin == binID && $0.isActive }
            .sorted { $0.name < $1.name }
        let wash = washSettings(binID)
        var groups: [String: [Garment]] = [:]
        for g in items { groups[g.dryType, default: []].append(g) }
        var machine: [Garment] = []
        var machineTypes: [(DrySettings, [Garment])] = []
        var takeOut: [TakeOutGroup] = []
        for (dryID, members) in groups.sorted(by: { a, b in a.value.count != b.value.count ? a.value.count > b.value.count : (zones[a.key]?.order ?? 0) < (zones[b.key]?.order ?? 0) }) {
            let s = drySettings(dryID)
            if s.isMachine {
                machine += members
                machineTypes.append((s, members))
            } else {
                takeOut.append(TakeOutGroup(dryType: dryID, name: zones[dryID]?.name ?? "Hang", method: s.method,
                                            instructions: drySummaryView(s), count: members.count, garments: members.map(ref)))
            }
        }
        var combo = MachineGroup()
        if !machineTypes.isEmpty {
            let heats = WashScale.heat.map(\.value), levels = WashScale.dryness.map(\.value)
            func idx(_ scale: [String], _ v: String?) -> Int { v.flatMap(scale.firstIndex) ?? 2 }
            let heatI = machineTypes.map { idx(heats, $0.0.heat) }.min()!
            let levelI = machineTypes.map { idx(levels, $0.0.dryness) }.min()!
            let hottest = machineTypes.map { idx(heats, $0.0.heat) }.max()!
            let heat = heats[heatI], level = levels[levelI]
            var reason = ""
            if hottest > heatI {
                let limiting = machineTypes.filter { idx(heats, $0.0.heat) == heatI }.flatMap(\.1)
                let names = limiting.prefix(2).map(\.name)
                reason = "\(Self.heatLabel[heat]!) because of the \(names.joined(separator: " and the "))"
                    + (limiting.count > 2 ? " (+\(limiting.count - 2) more)" : "")
            } else if machineTypes.count == 1, let dry = machineTypes[0].1.first?.dryType {
                reason = "All \(zones[dry]?.name ?? "machine dry")"
            }
            combo = MachineGroup(heat: heat, dryness: level, minutes: machineTypes.map { $0.0.minutes ?? 60 }.max(),
                                 label: "\(Self.heatLabel[heat]!), \(Self.drynessLabel[level]!)", reason: reason)
        }
        if atLeast("0.3.13"), !machine.isEmpty {
            // laundry.py `dry_by_hand`: unless a linked washer takes dryer heat, dryness or time.
            let settable = washer.mode == "device" && !washer.statusOnly && washer.fallback == nil
                && ["dry_heat", "dry_level", "dry_time"].contains { WasherConfig.entity(washer.roles, $0) != nil }
            if !settable {
                var bits = [Self.heatLabel[combo.heat ?? ""] ?? "", Self.drynessLabel[combo.dryness ?? ""] ?? ""]
                if let m = combo.minutes { bits.append("\(m) min") }
                combo.byHand = true
                combo.handText = "Set drying on the washer: " + bits.filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
        combo.count = machine.count
        combo.garments = machine.map(ref)
        combo.text = "Dry in machine: \(machine.count)" + (combo.label.isEmpty ? "" : " (\(combo.label))")
        var counts: [(String, Int)] = []
        for group in takeOut {
            if let i = counts.firstIndex(where: { $0.0 == group.method }) { counts[i].1 += group.count } else { counts.append((group.method, group.count)) }
        }
        let takeCount = counts.reduce(0) { $0 + $1.1 }
        let takeLabel = counts.map { "\(WashScale.methodWord($0.0)) \($0.1)" }.joined(separator: ", ")
        let fallback = capabilities.contains(Capability.washerFallback)
        return LoadPlan(washBin: binID, name: zone.name, count: items.count, wash: wash, washSummary: Self.washSummary(wash),
                        notes: wash.notes, cycleMinutes: wash.cycleMinutes,
                        suggested: items.filter(\.v3.careToConfirm).count, combo: washer.combo, machine: combo,
                        takeOut: TakeOutPlan(count: takeCount, label: takeLabel,
                                             text: "Take out before drying: \(takeCount)" + (takeLabel.isEmpty ? "" : " — \(takeLabel)"),
                                             groups: takeOut),
                        instructions: fallback ? Self.instructions(wash, dry: machine.isEmpty ? nil : combo) : [],
                        offline: fallback && washer.fallback != nil)
    }

    /// laundry.py `instructions`: the bin's settings as steps to set by hand.
    static func instructions(_ wash: WashSettings, dry: MachineGroup?) -> [String] {
        func word(_ value: String?) -> String {
            guard let value, !value.isEmpty else { return "—" }
            let text = value.replacingOccurrences(of: "_", with: " ")
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        var lines = ["Cycle: \(wash.cycle.isEmpty ? "Normal" : wash.cycle)", "Water temperature: \(word(wash.waterTemperature))",
                     "Spin: \(word(wash.spin))", "Soil level: \(word(wash.soil))", "Detergent: \(word(wash.detergent))",
                     "Softener / bleach compartment: \(word(wash.softener))"]
        let extras = [(wash.bubbleSoak, "bubble soak"), (wash.extraRinse, "extra rinse"), (wash.wrinklePrevent, "wrinkle prevent")]
            .filter(\.0).map(\.1)
        lines.append(extras.isEmpty ? "Options: none" : "Options: \(extras.joined(separator: ", "))")
        if let dry, !dry.label.isEmpty { lines.append("Dry (washer-dryer or dryer): \(dry.label)") }
        if !wash.notes.isEmpty { lines.append("Before washing: \(wash.notes)") }
        return lines
    }

    func memberPlan(_ plan: LoadPlan, _ user: User) -> LoadPlan {
        guard user.role == .member else { return plan }
        var plan = plan
        plan.machine.garments = plan.machine.garments.filter { $0.owner == user.owner }
        plan.machine.reason = ""
        plan.takeOut.groups = plan.takeOut.groups.map { group in
            var group = group
            group.garments = group.garments.filter { $0.owner == user.owner }
            return group
        }
        return plan
    }

    func takeOutText(_ record: FakeLoad) -> String {
        record.takeOutIDs.compactMap { garments[$0] }.map { g in
            "\(g.name): \(WashScale.methodWord(drySettings(g.dryType).method))\(g.v3.careDone.dryType ? "" : " (suggested)")"
        }.joined(separator: "; ")
    }

    func loadView(_ record: FakeLoad) -> Load {
        Load(id: record.id, washBin: record.washBin, name: record.name, mode: record.mode, combo: record.combo,
             phase: record.phase, started: record.started, washEnds: record.washEnds, ends: record.ends,
             finished: record.finished, dry: record.dry, applied: record.applied,
             machine: record.machineIDs.compactMap { garments[$0] }.map(ref),
             takeOut: record.takeOutIDs.compactMap { garments[$0] }.map(ref), takeOutText: takeOutText(record),
             status: record.mode == "device" || record.mode == "power" ? washer.status : nil, by: record.by,
             canPause: canPauseWasher, canResume: canResumeWasher, paused: washerPaused)
    }

    func memberLoad(_ load: Load?, _ user: User) -> Load? {
        guard var load, user.role == .member else { return load }
        load.machineCount = load.machine.count
        load.takeOutCount = load.takeOut.count
        if atLeast("0.3.14") { load.canResume = false }  // resuming is a remote start: admins only
        load.machine = load.machine.filter { $0.owner == user.owner }
        load.takeOut = load.takeOut.filter { $0.owner == user.owner }
        load.takeOutText = nil
        return load
    }

    func setLoadState(_ id: String, _ state: String, location: String? = Station.laundry) {
        guard var g = garments[id] else { return }
        g.state = state
        g.location = g.isTagged ? location : nil
        let now = HADate.string(clock())
        g.recentTaps = Array((g.recentTaps + [RecentTap(time: now, station: "load", event: state == "put_away" ? "clean" : state,
                                                        mode: "load")]).suffix(10))
        garments[id] = bump(g)
    }

    func washDone() {
        guard var record = loadRecord, record.phase == "washing" else { return }
        for id in record.takeOutIDs { setLoadState(id, GarmentState.drying.rawValue) }
        if record.machineIDs.isEmpty {
            record.phase = "done"
            record.finished = HADate.string(clock())
        } else {
            record.phase = "drying"
            if !record.combo { for id in record.machineIDs { setLoadState(id, GarmentState.drying.rawValue) } }
            record.ends = HADate.string(clock().addingTimeInterval(Double((record.dry.minutes ?? 60) * 60)))
        }
        loadRecord = record
    }

    func finishLoad() {
        guard var record = loadRecord else { return }
        for id in record.machineIDs where [GarmentState.inWash.rawValue, GarmentState.drying.rawValue].contains(garments[id]?.state ?? "") {
            setLoadState(id, GarmentState.putAway.rawValue)
        }
        for id in record.takeOutIDs where garments[id]?.state == GarmentState.inWash.rawValue {
            setLoadState(id, GarmentState.drying.rawValue)
        }
        record.phase = "done"
        record.finished = HADate.string(clock())
        loadRecord = record
    }

    func laundryLoads(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        case "zone/settings":
            try requireCapability(Capability.washSettings)
            try requireAdmin(user)
            guard let id = p["zone_id"]?.stringValue, let zone = zones[id] else { throw Failure(code: "unknown_zone", message: "Unknown zone") }
            let fields = zone.type == ZoneType.washBin ? Self.washFields : Self.dryFields
            var stored = zoneSettings[id] ?? [:]
            for (key, value) in p["settings"]?.objectValue ?? [:] {
                guard let allowed = fields[key] else {
                    throw Failure(code: "invalid_setting", message: "Unknown setting \(key)")
                }
                if value == .null { stored[key] = nil; continue }
                if let allowed, let text = value.stringValue, !allowed.contains(text) {
                    throw Failure(code: "invalid_setting", message: "\(text) isn't a valid \(key)")
                }
                stored[key] = value
            }
            zoneSettings[id] = stored
            broadcastChanged()
            return try JSONValue.from(zoneView(zone))
        case "load/plan":
            try requireCapability(Capability.loads)
            return try JSONValue.from(memberPlan(try plan(p["wash_bin"]?.stringValue ?? ""), user))
        case "load/start":
            try requireCapability(Capability.loads)
            if let record = loadRecord, record.phase != "done" {
                throw Failure(code: "load_running", message: "A load is already running; finish it first")
            }
            let plan = try plan(p["wash_bin"]?.stringValue ?? "")
            guard plan.count > 0 else { throw Failure(code: "empty_bin", message: "Nothing is in \(plan.name)") }
            let now = clock()
            idCounterV3 += 1
            var record = FakeLoad(
                id: "load\(idCounterV3)", washBin: plan.washBin, name: plan.name, mode: washer.mode == "off" ? "manual" : washer.mode,
                combo: washer.combo, phase: "washing", started: HADate.string(now),
                washEnds: HADate.string(now.addingTimeInterval(Double(plan.cycleMinutes * 60))),
                machineIDs: plan.machine.garments.map(\.id), takeOutIDs: plan.takeOut.groups.flatMap(\.garments).map(\.id),
                dry: LoadDry(heat: plan.machine.heat, dryness: plan.machine.dryness, minutes: plan.machine.minutes,
                             label: plan.machine.label, reason: plan.machine.reason,
                             byHand: atLeast("0.3.13") ? plan.machine.byHand : nil,
                             handText: atLeast("0.3.13") ? plan.machine.handText : nil), by: user.owner)
            let dryMinutes = record.machineIDs.isEmpty || !record.combo ? 0 : (record.dry.minutes ?? 60)
            record.ends = HADate.string(now.addingTimeInterval(Double((plan.cycleMinutes + dryMinutes) * 60)))
            // A linked washer gets the bin's settings, only while it isn't running.
            if record.mode == "device", !washer.statusOnly, washer.applySettings, washer.status?.running != true {
                let w = plan.wash
                record.applied = [AppliedSetting(role: "water_temperature", value: w.waterTemperature),
                                  AppliedSetting(role: "spin", value: w.spin), AppliedSetting(role: "soil", value: w.soil),
                                  AppliedSetting(role: "detergent", value: w.detergent)]
                // 0.3.11: only for an admin who sends confirm_remote_start.
                let confirmed = !capabilities.contains(Capability.remoteStartAdmin)
                    || (user.role == .admin && p["confirm_remote_start"]?.boolValue == true)
                if washer.remoteStart, washerRemoteControl, confirmed {
                    record.applied.append(AppliedSetting(role: "start", value: "start"))
                    washer.status = WasherStatus(running: true, phase: "washing", job: "wash")
                }
            }
            loadRecord = record
            broadcastChanged()
            return ["load": try JSONValue.from(memberLoad(loadView(record), user))]
        case "load/done":
            try requireCapability(Capability.loads)
            guard let record = loadRecord, record.phase != "done" else { throw Failure(code: "no_load", message: "No load is running") }
            if p["step"]?.stringValue == "wash", record.phase == "washing" {
                washDone()
            } else {
                if record.phase == "washing" { washDone() }
                finishLoad()
            }
            broadcastChanged()
            return ["load": try JSONValue.from(memberLoad(loadRecord.map(loadView), user))]
        case "load/cancel":
            try requireCapability(Capability.loads)
            loadRecord = nil
            broadcastChanged()
            return ["load": .null]
        case "load/dry_set":
            // v0.3.14: "Done, I set it" for drying set on the washer by hand.
            try requireCapability(Capability.drySetByHand)
            guard var record = loadRecord, record.dry.byHand == true else {
                throw Failure(code: "nothing_to_set", message: "This load has no drying to set by hand")
            }
            record.dry.handDone = true
            loadRecord = record
            broadcastChanged()
            return ["load": try JSONValue.from(memberLoad(loadView(record), user))]
        case "load/pause":
            // v0.3.9: the washer's own operating option (pause / run). Tap policy.
            try requireCapability(Capability.washerPause)
            let resume = p["resume"]?.boolValue ?? false
            if resume, atLeast("0.3.14"), user.role == .member {
                throw Failure(code: "remote_start_admin", message: "Only an admin can start the washer remotely")
            }
            guard resume ? canResumeWasher : canPauseWasher else {
                throw Failure(code: "cant_pause", message: !washerControllable ? "The washer isn't linked with remote control on"
                              : resume ? "The washer isn't paused" : "The washer isn't running")
            }
            washerPaused = !resume
            var status = washer.status ?? WasherStatus()
            status.job = resume ? "wash" : "paused"
            washer.status = status
            broadcastChanged()
            return ["load": try JSONValue.from(memberLoad(loadRecord.map(loadView), user))]
        default:
            return try laundryWasher(command, user: user)
        }
    }

    func laundryWasher(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        case "washer/devices":
            try requireCapability(Capability.washerLink)
            try requireAdmin(user)
            guard atLeast("0.3.12") else { return ["devices": try JSONValue.from(washerDevices.map(\.device))] }
            // 0.3.12/0.3.13: candidates best first, the rest under others, or why none.
            var devices = washerDevices.map { d -> WasherDevice in
                var device = d.device
                device.integration = d.detect.profileName
                device.rolesFilled = d.detect.roles.values.filter { $0 != nil }.count
                device.rolesTotal = WasherConfig.roleOrder.count
                device.combo = d.detect.combo
                return device
            }.sorted { ($0.rolesFilled ?? 0) > ($1.rolesFilled ?? 0) }
            for i in devices.indices { devices[i].best = i == 0 }
            let reason: String? = devices.isEmpty
                ? "No device in Home Assistant looks like a washer: none has a machine-state or cycle sensor, or washer/dryer in its name, with at least 4 washer features."
                : nil
            var answer: [String: JSONValue] = ["devices": try JSONValue.from(devices), "reason": JSONValue(reason),
                                               "power_sensors": try JSONValue.from(powerMeters)]
            if atLeast("0.3.13") { answer["others"] = try JSONValue.from(otherDevices) }
            return .object(answer)
        case "washer/power_candidates":
            try requireCapability(Capability.powerCandidates)
            try requireAdmin(user)
            return ["sensors": try JSONValue.from(powerMeters)]
        case "washer/detect":
            try requireCapability(Capability.washerLink)
            try requireAdmin(user)
            guard let device = washerDevices.first(where: { $0.device.id == p["device_id"]?.stringValue }) else {
                throw Failure(code: "unknown_device", message: "That device no longer exists")
            }
            var detect = device.detect
            if atLeast("0.3.13") { detect.rolesSummary = Self.rolesSummary(detect.roles) }
            return try JSONValue.from(detect)
        case "washer/config":
            try requireCapability(Capability.washerLink)
            try requireAdmin(user)
            // v0.3.9: any change to the mode, device or roles clears the fallback.
            if p["mode"] != nil || p["device_id"] != nil || p["roles"] != nil { washer.fallback = nil }
            if let mode = p["mode"]?.stringValue {
                guard ["manual", "device", "power", "off"].contains(mode) else { throw Failure(code: "invalid_mode", message: "\(mode) isn't a washer mode") }
                washer.mode = mode
            }
            if let id = p["device_id"]?.stringValue, id != washer.deviceID,
               let device = washerDevices.first(where: { $0.device.id == id }) {
                washer.deviceID = id
                washer.deviceName = device.device.name
                washer.profile = device.detect.profile
                washer.profileName = device.detect.profileName
                washer.statusOnly = device.detect.statusOnly
                washer.roles = device.detect.roles
                washer.combo = device.detect.combo
                if p["mode"] == nil { washer.mode = "device" }
            }
            for (role, value) in p["roles"]?.objectValue ?? [:] {
                guard WasherConfig.roleOrder.contains(role) else { throw Failure(code: "invalid_role", message: "Unknown role \(role)") }
                // 0.3.13: one entity per role (machine_state and job_state may share).
                if atLeast("0.3.13"), let entity = value.stringValue,
                   let other = washer.roles.first(where: { $0.key != role && $0.value == entity })?.key,
                   Set([role, other]) != Set(["machine_state", "job_state"]) {
                    throw Failure(code: "duplicate_role", message: "\(entity) is already \(WasherConfig.defaultRoleLabels[other] ?? other)")
                }
                washer.roles[role] = .some(value.stringValue)
            }
            if let v = p["combo"]?.boolValue { washer.combo = v }
            if let v = p["apply_settings"]?.boolValue { washer.applySettings = v }
            if let v = p["remote_start"]?.boolValue { washer.remoteStart = v }
            if let v = p["power_entity"] {
                // 0.3.12: validated against the live power sensors.
                if capabilities.contains(Capability.powerCandidates), let id = v.stringValue,
                   !powerMeters.contains(where: { $0.entityID == id }) {
                    throw Failure(code: "invalid_power_sensor", message: "\(id) isn't a live power sensor")
                }
                washer.powerEntity = v.stringValue
            }
            if let v = p["power_threshold"]?.doubleValue { washer.powerThreshold = v }
            if let v = p["power_quiet_minutes"]?.intValue { washer.powerQuietMinutes = v }
            if let v = p["power_dry_watts"]?.doubleValue { washer.powerDryWatts = v }
            if p.keys.contains(where: { $0 != "id" }) { broadcastChanged() }
            return try JSONValue.from(washerView)
        default:
            return nil
        }
    }

    var washerView: WasherConfig {
        var w = washer
        w.roleLabels = WasherConfig.defaultRoleLabels
        w.canPause = canPauseWasher
        w.canResume = canResumeWasher
        if capabilities.contains(Capability.remoteStartAdmin) {
            w.remoteStartAllowed = w.remoteStart && w.mode == "device" && !w.statusOnly && w.fallback == nil
        }
        if capabilities.contains(Capability.assignUnowned) {
            w.powerQuietMinutes = w.powerQuietMinutes ?? 5
            w.powerDryWatts = w.powerDryWatts ?? 700
        }
        if capabilities.contains(Capability.powerCandidates), w.mode == "power" { w.powerCandidates = powerMeters }
        if atLeast("0.3.13"), w.deviceID != nil {
            w.rolesSummary = Self.rolesSummary(w.roles, countsCalculated: atLeast("0.3.14"))
        }
        if capabilities.contains(Capability.washerFallback), w.fallback != nil {
            w.offlineText = WasherConfig.offlineFallbackText
            w.redetect = redetectView
        } else {
            w.fallback = nil
        }
        return w
    }

    /// `data`: care rules, the washer (members: mode, combo, status, profile name) and the load.
    func decorateLaundry(_ meta: inout SnapshotMeta, for user: User) {
        meta.careRules = capabilities.contains(Capability.careSuggest) ? careRulesView : []
        guard capabilities.contains(Capability.washerLink) || capabilities.contains(Capability.loads) else {
            meta.washer = nil
            meta.load = nil
            return
        }
        var w = washerView
        if user.role == .member {
            w = WasherConfig(mode: w.mode, profileName: w.profileName, combo: w.combo, status: w.status,
                             canPause: w.canPause, canResume: atLeast("0.3.14") ? false : w.canResume,
                             offlineText: w.offlineText,
                             remoteStartAllowed: w.remoteStartAllowed == nil ? nil : false)
        }
        meta.washer = w
        meta.load = memberLoad(loadRecord.map(loadView), user)
    }

    /// The integration version is at least `version` (features without a capability).
    func atLeast(_ version: String) -> Bool {
        integrationVersion.compare(version, options: .numeric) != .orderedAscending
    }

    /// laundry.py `roles_summary` (0.3.13); Time remaining is calculated from Completion time.
    static func rolesSummary(_ roles: [String: String?], countsCalculated: Bool = false) -> RolesSummary {
        let filled = WasherConfig.roleOrder.filter { WasherConfig.entity(roles, $0) != nil }
        let label = { (r: String) in WasherConfig.defaultRoleLabels[r] ?? r }
        var derived: [RolesSummary.Derived] = []
        if WasherConfig.entity(roles, "time_remaining") == nil, WasherConfig.entity(roles, "completion_time") != nil {
            derived.append(.init(role: "time_remaining", from: "completion_time", label: label("time_remaining"),
                                 text: "Calculated from \(label("completion_time"))"))
        }
        let derivedRoles = Set(derived.map(\.role))
        let missing = WasherConfig.roleOrder.filter { WasherConfig.entity(roles, $0) == nil && !derivedRoles.contains($0) }.map(label)
        let total = WasherConfig.roleOrder.count
        // 0.3.14 counts calculated roles apart: "14 of 19 roles filled · 1 calculated · 4 not available".
        let text = countsCalculated
            ? "\(filled.count) of \(total) roles filled" + (derived.isEmpty ? "" : " · \(derived.count) calculated")
                + (missing.isEmpty ? "" : " · \(missing.count) not available")
            : "\(filled.count) of \(total) roles filled" + (filled.count < total ? " · \(total - filled.count) not available on this washer" : "")
        return RolesSummary(rolesText: text, rolesFilled: filled.count, rolesTotal: total, rolesMissing: missing, rolesDerived: derived)
    }

    /// v0.3.9 `data.me` and `data.unowned_garments`.
    func decorateV039(_ meta: inout SnapshotMeta, for user: User) {
        guard isV039 else { return }
        meta.me = user.owner
        meta.unownedGarments = garments.values.filter { $0.owner == nil && $0.isActive && !$0.isDraft }.count
        // v0.3.14 `data.clean_to_put_away`: hub.clean_counts(); members get only their own.
        if capabilities.contains(Capability.cleanCounts) {
            let clean = garments.values.filter {
                $0.isActive && !$0.isDraft && $0.state == GarmentState.putAway.rawValue && $0.location == Station.laundry
            }
            var people: [String: Int] = [:]
            for g in clean { if let owner = g.owner { people[owner, default: 0] += 1 } }
            if user.role == .member {
                let mine = user.owner.flatMap { people[$0] } ?? 0
                meta.cleanCounts = CleanCounts(total: mine, byPerson: mine > 0 && user.owner != nil ? [user.owner!: mine] : [:])
            } else {
                meta.cleanCounts = CleanCounts(total: clean.count, byPerson: people)
            }
        }
    }
}

/// A learned care rule (the fake's storage form).
public struct FakeCareRule: Sendable, Hashable {
    public struct Key: Sendable, Hashable {
        public var color: String?
        public var material: String?
        public var kind: String?
        public init(color: String? = nil, material: String? = nil, kind: String? = nil) {
            self.color = color
            self.material = material
            self.kind = kind
        }
    }

    public var id: String
    public var key: Key
    public var washBin: String?
    public var dryType: String?
    public var uses = 1
    public var example: String?

    public init(id: String, key: Key, washBin: String?, dryType: String?, uses: Int = 1, example: String? = nil) {
        self.id = id
        self.key = key
        self.washBin = washBin
        self.dryType = dryType
        self.uses = uses
        self.example = example
    }
}

/// A washer device the fake can link, with what `washer/detect` finds on it.
public struct FakeWasherDevice: Sendable, Hashable {
    public var device: WasherDevice
    public var detect: WasherDetect
    public init(device: WasherDevice, detect: WasherDetect) {
        self.device = device
        self.detect = detect
    }

    /// Heather's Samsung washer-dryer on SmartThings: no dryer heat or dryness entities.
    public static let samsung: FakeWasherDevice = {
        let roles: [String: String?] = [
            "machine_state": "sensor.washer_machine_state", "job_state": "sensor.washer_job_state",
            "completion_time": "sensor.washer_completion_time", "time_remaining": nil, "progress": nil,
            "power": "sensor.washer_power", "remote_control": "binary_sensor.washer_remote_control",
            "water_temperature": "select.washer_water_temperature", "spin": "select.washer_spin_level",
            "soil": "select.washer_soil_level", "detergent": "select.washer_detergent_amount",
            "softener": "select.washer_softener_amount", "bubble_soak": "switch.washer_bubble_soak", "extra_rinse": nil,
            "wrinkle_prevent": "switch.washer_wrinkle_prevent", "dry_heat": nil, "dry_level": nil, "dry_time": nil,
            "start": "button.washer_start",
        ]
        let entities = roles.values.compactMap { $0 }.sorted().map {
            WasherDetect.Entity(entityID: $0, name: $0.split(separator: ".").last.map { String($0).replacingOccurrences(of: "_", with: " ").capitalized } ?? $0)
        }
        let device = WasherDevice(id: "dev_samsung", name: "Washer", manufacturer: "Samsung", model: "WD53DBA900", profile: "smartthings")
        return FakeWasherDevice(device: device, detect: WasherDetect(profile: "smartthings", profileName: "Samsung SmartThings",
                                                                     statusOnly: false, roles: roles, combo: true, device: device,
                                                                     entities: entities))
    }()
}

/// The load in progress (the fake's storage form).
struct FakeLoad: Sendable, Hashable {
    var id: String
    var washBin: String
    var name: String
    var mode: String
    var combo: Bool
    var phase: String
    var started: String
    var washEnds: String
    var ends: String?
    var finished: String?
    var machineIDs: [String]
    var takeOutIDs: [String]
    var dry: LoadDry
    var applied: [AppliedSetting] = []
    var by: String?
}


// MARK: - v0.3.16 purchase review (prefill.py, simplified)

extension FakeHAServer {
    /// `review_fields` for a card: what was seeded (the email's values), the card's own
    /// name / brand / colour / size, and a wash bin and dry type suggestion. With an
    /// owner whose closet has the same brand, the suggestion comes from their history.
    func reviewFields(_ card: PurchaseCard, owner: String?) -> ReviewFields {
        var fields = card.reviewFields ?? ReviewFields()
        func email(_ key: String, _ value: String?) {
            if fields[key] == nil, let value, !value.isEmpty { fields[key] = ReviewField(value: value, source: "email") }
        }
        email("name", card.name)
        email("brand", card.brand)
        // v0.3.18: a single-brand store's own brand when the email prints none.
        if fields["brand"] == nil, capabilities.contains(Capability.structuredReview),
           let house = Self.houseBrands[card.storeKey ?? ""] {
            fields["brand"] = ReviewField(value: house, source: "store")
        }
        email("color", card.color)
        if fields["size"] == nil, let size = card.size, !size.isEmpty {
            let norm = Self.normalizeSize(size)
            fields["size"] = ReviewField(value: size, source: "email", label: norm.label, system: norm.system, cut: norm.cut,
                                         raw: size)
        }
        if card.units > 1, fields["quantity"] == nil { fields["quantity"] = ReviewField(value: String(card.units), source: "email") }
        // Care or fabric text first (basis care / material), else the owner's history
        // with this brand (basis history); nothing to go on: left out ("Suggest for me").
        let care = fields["care"]?.value ?? "", material = fields["material"]?.value ?? ""
        let text = [care, material].joined(separator: " ")
        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            var probe = Garment(id: "probe", uids: [], name: card.name, owner: owner, washBin: "", dryType: "")
            probe.v3.care = care
            let s = suggestCare(probe, text: [card.color ?? "", text].joined(separator: " "))
            let basis = care.isEmpty ? "material" : "care"
            if let bin = s.washBin { fields["wash_bin"] = ReviewField(value: bin, source: "suggested", basis: basis) }
            if let dry = s.dryType { fields["dry_type"] = ReviewField(value: dry, source: "suggested", basis: basis) }
        } else if let past = owner.flatMap({ person in
            garments.values.filter { $0.owner == person && $0.brand != nil && $0.brand == card.brand }
                .sorted { $0.id < $1.id }.first
        }) {
            fields["wash_bin"] = ReviewField(value: past.washBin, source: "suggested", basis: "history")
            fields["dry_type"] = ReviewField(value: past.dryType, source: "suggested", basis: "history")
        }
        return fields
    }

    /// "L Tall" → L, letter, tall; "32x30" → numeric; else other (prefill.normalize_size, simplified).
    static func normalizeSize(_ text: String) -> GarmentSize {
        let words = text.split(separator: " ").map(String.init)
        let cuts = ["tall", "petite", "plus", "maternity", "long", "short", "regular", "slim", "w", "wide"]
        let cut = words.dropFirst().first { cuts.contains($0.lowercased()) }?.lowercased()
        let head = words.first ?? text
        let letters: Set<String> = ["XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL", "1X", "2X", "3X"]
        let system = letters.contains(head.uppercased()) ? "letter"
            : head.allSatisfy({ $0.isNumber || $0 == "x" || $0 == "." }) ? "numeric" : "other"
        return GarmentSize(label: system == "letter" ? head.uppercased() : head, system: system, cut: cut == "w" ? "wide" : cut)
    }

    /// `new_garment` `fields`: saved as set by the user.
    func applyReviewFields(_ g: inout Garment, _ fields: [String: JSONValue]) {
        if let name = fields["name"]?.stringValue, !name.isEmpty { g.name = name }
        if let brand = fields["brand"] { g.brand = brand.stringValue }
        var description = g.description ?? GarmentDescription()
        if let color = fields["color"] {
            description.colors = color.stringValue.map { [NamedColor(name: $0, hex: Taxonomy.colorHex($0))] }
        }
        if let material = fields["material"] { description.material = material.stringValue.map { [$0] } }
        g.description = description
        if let care = fields["care"] { g.v3.care = care.stringValue }
    }
}
