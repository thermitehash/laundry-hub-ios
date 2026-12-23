import Foundation
import HAClient
import LaundryAPI

/// Laundry Hub v0.3.0–v0.3.4 in the fake server: outings and the pile, fit,
/// suggestions, "Still want this?", stats, try-ons and smart add. Shapes follow
/// docs/app-api.md; the logic is deliberately simple (no AI, fixed answers).
extension FakeHAServer {
    // MARK: State the v0.3 commands keep

    /// Try-ons by id (v0.3.2).
    public func seedTryons(_ list: [TryOn]) {
        for item in list { tryonRecords[item.id] = item }
        broadcastChanged()
    }

    /// Smart-add answers for a URL (tests); the default reads the host.
    public func setImportBlocked(_ blocked: Bool) { importBlocked = blocked }

    public func setOwnerSettings(_ owner: String, _ change: @Sendable (inout OwnerSettings) -> Void) {
        var settings = meta.owners[owner] ?? OwnerSettings()
        change(&settings)
        meta.owners[owner] = settings
        broadcastChanged()
    }

    public func setSuggestion(_ suggestion: Suggestion, for owner: String) {
        meta.suggestions[owner] = suggestion
        broadcastChanged()
    }

    public var tryonList: [TryOn] { Array(tryonRecords.values) }

    public func seedDrafts(names: [String], owner: String) {
        for (index, name) in names.enumerated() {
            idCounter += 1
            var g = Garment(id: "D\(idCounter)", uids: [], name: name, owner: owner,
                            washBin: zones.values.first { $0.type == ZoneType.washBin }?.id ?? "",
                            dryType: zones.values.first { $0.type == ZoneType.dryType }?.id ?? "",
                            state: GarmentState.putAway.rawValue, created: HADate.string(clock().addingTimeInterval(Double(index))),
                            lifecycle: Lifecycle.draft)
            g.brand = index == 0 ? "Uniqlo" : nil
            g.v3.draft = DraftInfo(created: g.created, readBy: "ai", fieldsRead: index == 0 ? ["name", "brand", "colors"] : ["name"],
                                   duplicates: index == 1 ? Duplicates(count: 2, text: "You have 2 black jeans", garmentIDs: []) : nil)
            garments[g.id] = bump(g)
        }
        broadcastChanged()
    }

    /// Someone else's "Attach tag" session (v0.3.0 `link_busy` tests and screenshots).
    public func simulateLinkSession(garmentID: String, by name: String, token: String) {
        pendingLink = (garmentID, false, clock().addingTimeInterval(110), nil, name, token)
        broadcastChanged()
    }
    public var draftList: [Garment] { garments.values.filter(\.isDraft) }

    func requireCapability(_ capability: String) throws {
        guard capabilities.contains(capability) else { throw Failure(code: "unknown_command", message: "Unknown command.") }
    }

    func ownerFor(_ p: [String: JSONValue], _ user: User) throws -> String {
        if user.role == .member {
            guard let owner = user.owner else { throw Failure(code: "no_owner_mapping", message: "No person for this user") }
            if let asked = p["owner"]?.stringValue, asked != owner {
                throw Failure(code: "owner_not_allowed", message: "You can only use your own")
            }
            return owner
        }
        return p["owner"]?.stringValue ?? meta.owners.keys.sorted().first ?? garments.values.compactMap(\.owner).sorted().first
            ?? "person.admin"
    }

    // MARK: Snapshot extras

    func decorateV3(_ meta: inout SnapshotMeta, for user: User) {
        let owners = Set(garments.values.compactMap(\.owner)).union(meta.owners.keys).union(tryonRecords.values.compactMap(\.owner))
        if capabilities.contains(Capability.suggestions) {
            meta.stats = Dictionary(uniqueKeysWithValues: owners.map { ($0, stats(for: $0)) })
        } else {
            meta.stats = [:]
            meta.suggestions = [:]
        }
        meta.wearing = capabilities.contains(Capability.wearingToday)
            ? Dictionary(uniqueKeysWithValues: owners.compactMap { o in wearingView(o).map { (o, $0) } }) : [:]
        meta.tryons = capabilities.contains(Capability.tryons)
            ? Dictionary(uniqueKeysWithValues: owners.map { ($0, tryonSummary(for: $0)) }) : [:]
        meta.drafts = garments.values.filter { $0.isDraft && canSee($0, user) }.sorted { $0.id < $1.id }.map(view)
        if user.role == .member {
            let mine: (String) -> Bool = { $0 == user.owner }
            meta.suggestions = meta.suggestions.filter { mine($0.key) }
            meta.stats = meta.stats.filter { mine($0.key) }
            meta.wearing = meta.wearing.filter { mine($0.key) }
            meta.tryons = meta.tryons.filter { mine($0.key) }
        }
    }

    // MARK: Commands

    /// Split by feature: one big switch overflows the cooperative threads' stacks.
    func handleV3(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        for group in [v3Outings, v3Fit, v3Suggestions, v3Lifecycle, v3Tryons, v3Smart, laundryCare, laundryLoads, v0318Review, v0319Closets,
                      v0328Wearing] {
            if let answer = try group(command, user) { return answer }
        }
        return nil
    }

    func v3Outings(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Outings and the pile (v0.3.0)
        case "garment/pile_action":
            try requireCapability(Capability.wearTracking)
            var g = try writableGarment(p, user)
            guard g.isOut else { throw Failure(code: "not_out", message: "\(g.name) isn't out") }
            if p["action"]?.stringValue == "laundry" {
                g.state = GarmentState.inWash.rawValue
                g.location = g.isTagged ? Station.laundry : nil
                g.v3.washCount += 1
            } else {
                g.state = GarmentState.putAway.rawValue
                // v0.3.20: where it came from, else the owner's default closet, else as before.
                let cameFrom = g.lastSeen?.station.flatMap { isKnownCloset($0) ? $0 : nil }
                g.location = cameFrom ?? defaultCloset(for: g.owner) ?? (g.isTagged ? knownClosetIDs().first : nil)
            }
            g.v3.out = nil
            g.wornSince = nil
            return ["garment": try save(g)]

        // v0.3.29 (garment_structured): the review's pickers on a garment; only what changed.
        case "garment/structured":
            try requireCapability(Capability.garmentStructured)
            var g = try writableGarment(p, user)
            guard let values = try? p["review"]?.decode(StructuredValues.self) else {
                throw Failure(code: "invalid_review_value", message: "Review values must be an object")
            }
            let before = view(g).v3.structured ?? StructuredValues()
            if user.role != .admin {
                var onlySize = before
                onlySize.size = values.size
                guard onlySize == values else {
                    throw Failure(code: "forbidden", message: "Only an admin can change this garment's description")
                }
            }
            if values.size != before.size {
                if let size = values.size {
                    var gs = g.size ?? GarmentSize()
                    gs.label = size.system == "waist-inseam" ? size.waist.flatMap { w in size.inseam.map { "\(w)x\($0)" } } : size.label
                    gs.system = size.system == "shoe" ? "shoe-us" : size.system
                    gs.length = size.length
                    gs.cut = size.length ?? "n/a"
                    gs.waist = size.waist
                    gs.inseam = size.inseam
                    g.size = gs
                } else { g.size = nil }
            }
            var d = g.description ?? GarmentDescription()
            if values.kind != before.kind, let kind = values.kind { d.type = kind }
            if values.colors != before.colors {
                d.colors = values.colors.map { c in NamedColor(name: c.shade ?? c.family, hex: Taxonomy.colorHex(c.shade ?? c.family)) }
            }
            if values.pattern != before.pattern { d.pattern = values.pattern }
            if values.materials != before.materials { d.material = values.materials.isEmpty ? nil : values.materials.map(\.name) }
            g.description = d
            if values.careSymbols != before.careSymbols {
                g.v3.labelDetails = GarmentLabelDetails(careSymbols: values.careSymbols)
            }
            g.v3.structured = values
            return ["garment": try save(g)]

        // v0.3.20 (standby_manual): on the standby pile by hand, tagged or not.
        case "garment/standby":
            try requireCapability(Capability.standbyManual)
            var g = try writableGarment(p, user)
            guard g.lifecycle == Lifecycle.active.rawValue else {
                throw Failure(code: "invalid_action", message: "\(g.name) isn't active")
            }
            let now = HADate.string(clock())
            if !g.isOut, g.state == GarmentState.putAway.rawValue {
                g.wearCount += 1
                g.lastWorn = now
            }
            g.v3.out = OutInfo(since: g.isOut ? (g.v3.out?.since ?? now) : now, pile: true, wearLogged: true)
            g.state = GarmentState.wearing.rawValue
            g.location = nil
            g.stateSource = "manual"
            g.stateUpdated = now
            return ["garment": try save(g)]

        default:
            return nil
        }
    }

    func v3Fit(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Fit (v0.3.0)
        case "fit/answer":
            try requireCapability(Capability.fit)
            var g = try writableGarment(p, user)
            let wasTightness = g.v3.fitQuestion?.stage == "tightness"
            let tight = p["tightness"]?.intValue
            g.v3.fitQuestion = nil
            var followUp = false
            if wasTightness, tight != nil {
                followUp = true
                g.v3.fitQuestion = FitQuestion(askedAt: HADate.string(clock()), kind: "details", reason: "follow_up",
                                               stage: "details", text: "A bit more about the \(g.name)?",
                                               lengthLabel: g.v3.lengthLabel ?? "length")
            }
            if let tight, abs(tight) == 2 { g.v3.fitHints = ["extreme"] }
            let saved = try save(g)
            return ["hints": JSONValue(g.v3.fitHints), "retire_suggested": .bool(g.v3.retireSuggested),
                    "follow_up": .bool(followUp), "garment": saved]
        case "fit/skip":
            try requireCapability(Capability.fit)
            var g = try writableGarment(p, user)
            g.v3.fitQuestion = nil
            return ["garment": try save(g)]
        case "fit/retire_dismiss":
            try requireCapability(Capability.fit)
            var g = try writableGarment(p, user)
            g.v3.retireSuggested = false
            return ["garment": try save(g)]
        case "fit/pause":
            try requireCapability(Capability.fit)
            let owner = try ownerFor(p, user)
            let until = HADate.string(clock().addingTimeInterval(30 * 86_400))
            var settings = meta.owners[owner] ?? OwnerSettings()
            settings.fitPausedUntil = until
            meta.owners[owner] = settings
            for (id, var g) in garments where g.owner == owner && g.v3.fitQuestion != nil {
                g.v3.fitQuestion = nil
                garments[id] = bump(g)
            }
            broadcastChanged()
            return ["paused_until": .string(until), "owner": .string(owner)]
        case "owner/settings":
            guard capabilities.contains(Capability.fit) || capabilities.contains(Capability.wearTracking) else {
                throw Failure(code: "unknown_command", message: "Unknown command.")
            }
            let owner = try ownerFor(p, user)
            var settings = meta.owners[owner] ?? OwnerSettings()
            if let v = p["fit_enabled"]?.boolValue { settings.fitEnabled = v }
            if let v = p["child"]?.boolValue { settings.child = v }
            if let v = p["show_fit_scores"]?.boolValue { settings.showFitScores = v }
            if let reminder = p["pile_reminder"] {
                if let v = reminder["enabled"]?.boolValue { settings.pileReminder.enabled = v }
                if let v = reminder["time"]?.stringValue { settings.pileReminder.time = v }
            }
            if let schedule = p["schedule"] {
                settings.schedule = try Self.merge(schedule, into: settings.schedule ?? Self.defaultSchedule)
            }
            meta.owners[owner] = settings
            // "Show fit scores" decides whether garments carry `fit`.
            for (id, var g) in garments where g.owner == owner {
                let score = settings.showFitScores ? (g.v3.fit ?? FitScore(score: 82, confidence: 0.7)) : nil
                if g.v3.fit != score {
                    g.v3.fit = score
                    garments[id] = bump(g)
                }
            }
            broadcastChanged()
            // The server always fills in the defaults (schedule.py DEFAULT_SCHEDULE).
            if settings.schedule == nil, capabilities.contains(Capability.suggestions) { settings.schedule = Self.defaultSchedule }
            var out = try JSONValue.from(settings)
            if case .object(var dict) = out {
                dict["owner"] = .string(owner)
                out = .object(dict)
            }
            return out

        default:
            return nil
        }
    }

    static let defaultSchedule = DaySchedule(
        source: "schedule", shiftStart: "07:00",
        week: ["mon": "work", "tue": "work", "wed": "work", "thu": "work", "fri": "work", "sat": "off", "sun": "off"],
        shiftHours: 12, evening: "21:00")

    /// websocket.py `_SCHEDULE` and `ws_owner_settings`: bad values are refused, the rest is merged.
    static func merge(_ schedule: JSONValue, into old: DaySchedule) throws -> DaySchedule {
        func bad(_ key: String) -> Failure { Failure(code: "invalid_format", message: "Invalid \(key)") }
        func dayType(_ value: JSONValue, _ key: String) throws -> String {
            guard let text = value.stringValue, DayType(rawValue: text) != nil else { throw bad(key) }
            return text
        }
        func isDay(_ text: String) -> Bool { text.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil }
        var new = old
        for (key, value) in schedule.objectValue ?? [:] {
            switch key {
            case "source":
                guard let text = value.stringValue, DaySource(rawValue: text) != nil else { throw bad(key) }
                new.source = text
            case "calendar":
                guard value.isNull || value.stringValue?.wholeMatch(of: #/calendar\.[a-z0-9_]+/#) != nil else { throw bad(key) }
                new.calendar = value.stringValue
            case "week":
                for (day, kind) in value.objectValue ?? [:] {
                    guard DaySchedule.weekdays.contains(day) else { throw bad(key) }
                    new.week[day] = try dayType(kind, key)
                }
            case "rotation":
                if value.isNull { new.rotation = nil; continue }
                guard let anchor = value["anchor"]?.stringValue, isDay(anchor), let pattern = value["pattern"]?.arrayValue,
                      (1...DaySchedule.maxRotation).contains(pattern.count) else { throw bad(key) }
                new.rotation = .init(anchor: anchor, pattern: try pattern.map { try dayType($0, key) })
            case "shift_start", "morning", "evening":
                guard let text = value.stringValue, text.wholeMatch(of: #/([01]\d|2[0-3]):[0-5]\d/#) != nil else { throw bad(key) }
                if key == "shift_start" { new.shiftStart = text } else if key == "morning" { new.morning = text } else { new.evening = text }
            case "shift_hours":
                guard let hours = value.doubleValue, (1...48).contains(hours) else { throw bad(key) }
                new.shiftHours = hours
            case "uniform":
                guard let on = value.boolValue else { throw bad(key) }
                new.uniform = on
            case "deliver":
                guard let text = value.stringValue, ["off", "morning", "before_shift"].contains(text) else { throw bad(key) }
                new.deliver = text
            case "overrides":
                for (day, kind) in value.objectValue ?? [:] {
                    guard isDay(day) else { throw bad(key) }
                    new.overrides[day] = try kind.isNull ? nil : dayType(kind, key)
                }
            default: throw bad(key)
            }
        }
        return new
    }

    func v3Suggestions(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Suggestions and stats (v0.3.1)
        case "suggest/get":
            try requireCapability(Capability.suggestions)
            let owner = try ownerFor(p, user)
            if p["refresh"]?.boolValue == false, let latest = meta.suggestions[owner] { return try JSONValue.from(latest) }
            let suggestion = suggest(for: owner, context: p["context"]?.stringValue ?? "auto")
            meta.suggestions[owner] = suggestion
            broadcastChanged()
            return try JSONValue.from(suggestion)
        case "suggest/respond":
            try requireCapability(Capability.suggestions)
            let owner = try ownerFor(p, user)
            guard var suggestion = meta.suggestions[owner],
                  let index = suggestion.outfits.firstIndex(where: { $0.id == p["outfit_id"]?.stringValue }) else {
                throw Failure(code: "unknown_outfit", message: "That suggestion is no longer the latest")
            }
            let response = p["response"]?.stringValue ?? "wear"
            suggestion.outfits[index].response = response
            if response == "wear" { wearingPicks[owner] = nil }  // v0.3.28
            if response == "skip" {
                for id in suggestion.outfits[index].garmentIDs {
                    guard var g = garments[id] else { continue }
                    g.v3.skipCount += 1
                    garments[id] = bump(g)
                }
            }
            meta.suggestions[owner] = suggestion
            broadcastChanged()
            return ["outfit": try JSONValue.from(suggestion.outfits[index])]
        case "stats/get":
            try requireCapability(Capability.suggestions)
            return try JSONValue.from(stats(for: try ownerFor(p, user)))

        default:
            return nil
        }
    }

    func v3Lifecycle(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Keep, store, donate, sell (v0.3.1)
        case "garment/still_want":
            try requireCapability(Capability.donateSell)
            var g = try writableGarment(p, user)
            g.v3.stillWant = nil
            switch p["choice"]?.stringValue {
            case "store": g.lifecycle = Lifecycle.stored.rawValue
            case "donate": g.lifecycle = Lifecycle.donated.rawValue; g.uids = []
            case "sell":
                g.lifecycle = Lifecycle.forSale.rawValue
                g.v3.listing = listing(for: g)
            default: g.v3.skipCount = 0
            }
            g.v3.lifecycleChanged = HADate.string(clock())
            return ["garment": try save(g)]
        case "garment/lifecycle":
            try requireCapability(Capability.donateSell)
            var g = try writableGarment(p, user)
            guard let value = p["lifecycle"]?.stringValue.flatMap(Lifecycle.init), value != .returned else {
                throw Failure(code: "invalid_format", message: "Unknown lifecycle")
            }
            g.lifecycle = value.rawValue
            if value.freesTags { g.uids = [] }
            if value == .forSale, g.v3.listing == nil { g.v3.listing = listing(for: g) }
            g.v3.lifecycleChanged = HADate.string(clock())
            return ["garment": try save(g)]
        case "garment/listing":
            try requireCapability(Capability.donateSell)
            var g = try writableGarment(p, user)
            g.v3.listing = listing(for: g)
            _ = try save(g)
            return ["listing": try JSONValue.from(g.v3.listing)]

        default:
            return nil
        }
    }

    func v3Tryons(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Try-ons (v0.3.2)
        case "tryon/list":
            try requireCapability(Capability.tryons)
            return try JSONValue.from(tryonSummary(for: try ownerFor(p, user)))
        case "tryon/from_card":
            try requireCapability(Capability.tryons)
            guard let cardID = p["card_id"]?.stringValue, var card = cards[cardID] else {
                throw Failure(code: "not_found", message: "Card not found")
            }
            if card.owner == nil, capabilities.contains(Capability.tryonAssign) {
                // v0.3.9: assigned first, to `owner` (admins) or the acting person.
                let wanted = p["owner"]?.stringValue ?? user.owner
                if user.role == .member, wanted != user.owner {
                    throw Failure(code: "unauthorized", message: "You can only say a purchase was yours")
                }
                guard let wanted else { throw Failure(code: "owner_needed", message: "Whose was this? Choose the person it was for") }
                card.owner = wanted
            }
            if user.role == .member, card.owner != user.owner { throw Failure(code: "unauthorized", message: "Unauthorized") }
            idCounterV3 += 1
            let item = TryOn(id: "t\(idCounterV3)", owner: card.owner, at: HADate.string(clock()), source: "card",
                             cardID: card.id, store: card.store, storeKey: card.storeKey, orderRef: card.orderRef,
                             name: card.name, brand: card.brand, size: card.size, price: card.unitPrice,
                             currency: card.currency, productURL: card.productURL, outcome: "returning",
                             reasons: p["reasons"]?.arrayValue?.compactMap(\.stringValue) ?? [], note: p["note"]?.stringValue)
            tryonRecords[item.id] = item
            card.status = "archived"
            card.tryonID = item.id
            cards[cardID] = bump(card)
            broadcastChanged()
            return ["tryon": try JSONValue.from(item), "card": try JSONValue.from(signedCard(cards[cardID]!))]
        case "garment/returned":
            try requireCapability(Capability.tryons)
            var g = try writableGarment(p, user)
            idCounterV3 += 1
            let item = TryOn(id: "t\(idCounterV3)", owner: g.owner, at: HADate.string(clock()), source: "garment",
                             garmentID: g.id, store: g.purchase?.store, name: g.name, brand: g.brand, size: g.size?.label,
                             price: g.purchase?.price, currency: g.purchase?.currency, outcome: "returning",
                             reasons: p["reasons"]?.arrayValue?.compactMap(\.stringValue) ?? [], note: p["note"]?.stringValue)
            tryonRecords[item.id] = item
            g.lifecycle = Lifecycle.returned.rawValue
            g.uids = []
            g.v3.tryon = TryonRef(id: item.id, outcome: item.outcome, reasons: item.reasons)
            return ["tryon": try JSONValue.from(item), "garment": try save(g)]
        case "tryon/update":
            try requireCapability(Capability.tryons)
            guard let id = p["tryon_id"]?.stringValue, var item = tryonRecords[id] else {
                throw Failure(code: "unknown_tryon", message: "That try-on is gone")
            }
            if user.role == .member, item.owner != user.owner { throw Failure(code: "unauthorized", message: "Unauthorized") }
            if let v = p["outcome"]?.stringValue {
                item.outcome = v
                if v == "refunded" { item.refund = Refund(amount: item.price, currency: item.currency, at: HADate.string(clock())) }
                if v == "returned" { item.returnedAt = HADate.string(clock()) }
            }
            if let v = p["reasons"]?.arrayValue { item.reasons = v.compactMap(\.stringValue) }
            if let v = p["note"]?.stringValue { item.note = v }
            if let v = p["size"]?.stringValue { item.size = v }
            tryonRecords[id] = item
            broadcastChanged()
            return ["tryon": try JSONValue.from(item)]
        case "tryon/delete":
            try requireCapability(Capability.tryons)
            guard let id = p["tryon_id"]?.stringValue, let item = tryonRecords[id] else {
                throw Failure(code: "unknown_tryon", message: "That try-on is gone")
            }
            if user.role == .member, item.owner != user.owner { throw Failure(code: "unauthorized", message: "Unauthorized") }
            tryonRecords[id] = nil
            broadcastChanged()
            return [:]
        case "tryon/add":
            try requireCapability(Capability.tryons)
            let owner = try ownerFor(p, user)
            idCounterV3 += 1
            let outcome = p["outcome"]?.stringValue ?? "not_bought"
            var item = TryOn(id: "t\(idCounterV3)", owner: owner, at: HADate.string(clock()), source: "in_store",
                             store: p["store"]?.stringValue, name: p["name"]?.stringValue, brand: p["brand"]?.stringValue,
                             size: p["size"]?.stringValue, price: p["price"]?.doubleValue, currency: p["currency"]?.stringValue,
                             outcome: outcome, reasons: p["reasons"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            var garmentJSON: JSONValue = .null
            if outcome == "kept" {
                idCounter += 1
                let id = "G-store-\(idCounter)"
                var g = Garment(id: id, uids: [], name: item.name ?? item.brand ?? "New garment", owner: owner,
                                washBin: zones.values.first { $0.type == ZoneType.washBin }?.id ?? "",
                                dryType: zones.values.first { $0.type == ZoneType.dryType }?.id ?? "",
                                state: GarmentState.putAway.rawValue, created: HADate.string(clock()))
                g.brand = item.brand
                g.size = item.size.map { GarmentSize(label: $0) }
                g.purchase = PurchaseInfo(store: item.store, price: item.price, currency: item.currency)
                item.garmentID = id
                garmentJSON = try save(g)
            }
            tryonRecords[item.id] = item
            broadcastChanged()
            return ["tryon": try JSONValue.from(item), "garment": garmentJSON]
        case "tryon/read_label":
            try requireCapability(Capability.tryons)
            guard meta.wardrobe.aiEntity != nil else {
                throw Failure(code: "ai_not_configured", message: "Choose an AI Task entity to read labels")
            }
            let owner = try ownerFor(p, user)
            var label = LabelRead(brand: "Old Navy", name: "Wow Jeans", size: "M", price: 34.99, material: "cotton, elastane",
                                  care: "Machine wash cold")
            label.triedBefore = tryonRecords.values.first { $0.owner == owner && $0.brand == label.brand }
                .map { TriedBefore(tryonID: $0.id, at: $0.at, size: $0.size, outcome: $0.outcome, reasons: $0.reasons) }
            label.sizeNotes = tryonSummary(for: owner).notes(forBrand: label.brand)
            return try JSONValue.from(label)

        default:
            return nil
        }
    }

    func v3Smart(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        // Smart add (v0.3.4)
        case "import/preview":
            try requireCapability(Capability.smartAdd)
            let url = p["url"]?.stringValue ?? ""
            guard URL(string: url)?.host() != nil else { throw Failure(code: "invalid_url", message: "That isn't a link") }
            if importBlocked || url.contains("blocked") {
                throw Failure(code: "import_needs_screenshot",
                              message: "The store didn't let Laundry Hub read the page. You can add a screenshot of the page instead.")
            }
            return try JSONValue.from(preview(url: url, method: "store_data", owner: try ownerFor(p, user)))
        case "import/screenshot":
            try requireCapability(Capability.smartAdd)
            return try JSONValue.from(preview(url: p["url"]?.stringValue, method: "ai_screenshot", owner: try ownerFor(p, user)))
        case "garment/from_photos":
            try requireCapability(Capability.smartAdd)
            let count = p["photos"]?.arrayValue?.count ?? 0
            guard (1...3).contains(count) else { throw Failure(code: "invalid_format", message: "Add 1 to 3 photos") }
            return try JSONValue.from(preview(url: nil, method: "ai_photo", owner: try ownerFor(p, user)))
        case "import/save":
            try requireCapability(Capability.smartAdd)
            guard let token = p["token"]?.stringValue, let preview = smartPreviews[token] else {
                throw Failure(code: "not_found", message: "That preview expired. Read the link again.")
            }
            var g: Garment
            if p["garment_id"] != nil {
                g = try writableGarment(p, user)
            } else {
                idCounter += 1
                g = Garment(id: "G-smart-\(idCounter)", uids: [], name: preview.name ?? "New garment",
                            owner: try ownerFor(p, user),
                            washBin: zones.values.first { $0.type == ZoneType.washBin }?.id ?? "",
                            dryType: zones.values.first { $0.type == ZoneType.dryType }?.id ?? "",
                            state: GarmentState.putAway.rawValue, created: HADate.string(clock()))
            }
            let edits = p["edits"] ?? [:]
            func text(_ key: String, _ fallback: String?) -> String? {
                if let value = edits[key] { return value.stringValue }
                return fallback
            }
            g.name = text("name", preview.name) ?? g.name
            g.brand = text("brand", preview.brand)
            g.size = text("size", preview.size?.label).map { GarmentSize(label: $0, system: preview.size?.system) }
            var description = g.description ?? GarmentDescription()
            if let color = text("color", preview.colors.map(\.name).joined(separator: ", ")), !color.isEmpty {
                description.colors = color.split(separator: ",").map {
                    let name = $0.trimmingCharacters(in: .whitespaces)
                    return NamedColor(name: name, hex: Taxonomy.colorHex(name))
                }
            }
            if let material = text("material", preview.material.joined(separator: ", ")), !material.isEmpty {
                description.material = material.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            description.type = description.type ?? preview.type
            g.description = description
            g.v3.care = text("care", preview.care)
            var purchase = preview.purchase ?? PurchaseInfo()
            purchase.store = text("store", purchase.store)
            if let price = edits["price"] { purchase.price = price.doubleValue } else if let price = preview.purchase?.price { purchase.price = price }
            g.purchase = purchase
            g.v3.stylingNotes = preview.stylingNotes
            g.v3.styledWith = preview.styledWith
            g.v3.relatedItems = preview.relatedItems
            smartPreviews[token] = nil
            return try save(g)
        case "garment/refresh_from_link":
            try requireCapability(Capability.smartAdd)
            var g = try writableGarment(p, user)
            guard g.purchase?.productURL != nil else { throw Failure(code: "no_link", message: "This garment has no product link") }
            var filled: [String] = []
            if g.v3.care == nil { g.v3.care = "Machine wash cold. Tumble dry low."; filled.append("care") }
            if g.description?.material?.isEmpty != false {
                var d = g.description ?? GarmentDescription()
                d.material = ["cotton"]
                g.description = d
                filled.append("material")
            }
            if g.v3.stylingNotes == nil {
                g.v3.stylingNotes = "Cuffed at the ankle with a tucked tee"
                g.v3.styledWith = ["fitted tee"]
                filled.append("styling_notes")
            }
            return ["filled": JSONValue(filled), "method": "store_data", "garment": try save(g)]
        case "garment/drafts":
            try requireCapability(Capability.smartAdd)
            let action = p["action"]?.stringValue ?? "list"
            var done: [String] = []
            switch action {
            case "create":
                let photos = p["photos"]?.arrayValue ?? []
                guard (1...20).contains(photos.count) else { throw Failure(code: "invalid_format", message: "Add photos") }
                let owner = try ownerFor(p, user)
                for (index, _) in photos.enumerated() {
                    idCounter += 1
                    var g = Garment(id: "D\(idCounter)", uids: [], name: Self.draftNames[index % Self.draftNames.count],
                                    owner: owner, washBin: zones.values.first { $0.type == ZoneType.washBin }?.id ?? "",
                                    dryType: zones.values.first { $0.type == ZoneType.dryType }?.id ?? "",
                                    state: GarmentState.putAway.rawValue,
                                    created: HADate.string(clock().addingTimeInterval(Double(index))), lifecycle: Lifecycle.draft)
                    g.brand = index.isMultiple(of: 2) ? "Uniqlo" : nil
                    g.v3.draft = DraftInfo(created: g.created, readBy: "ai", fieldsRead: g.brand == nil ? ["name"] : ["name", "brand"])
                    garments[g.id] = bump(g)
                    done.append(g.id)
                }
            case "edit", "keep", "discard":
                let edits = p["edits"] ?? [:]
                if edits["owner"] != nil, user.role == .member {
                    throw Failure(code: "owner_not_allowed", message: "You can't change a draft's owner")
                }
                for id in p["garment_ids"]?.arrayValue?.compactMap(\.stringValue) ?? [] {
                    guard var g = garments[id], g.isDraft, canSee(g, user) else {
                        throw Failure(code: "unauthorized", message: "That isn't one of your drafts")
                    }
                    if action == "discard" {
                        garments[id] = nil
                        tombstone(id, .garment)
                    } else {
                        applyDraftEdits(&g, edits)
                        if action == "keep" {
                            g.lifecycle = Lifecycle.active.rawValue
                            g.v3.draft = nil
                        }
                        garments[id] = bump(g)
                    }
                    done.append(id)
                }
            default: break
            }
            broadcastChanged()
            let ownerFilter = user.role == .member ? user.owner : p["owner"]?.stringValue
            let drafts = garments.values.filter { $0.isDraft && canSee($0, user) && (ownerFilter == nil || $0.owner == ownerFilter) }
                .sorted { ($0.created, $0.id) < ($1.created, $1.id) }.map(view)
            return ["drafts": try JSONValue.from(drafts), "count": .number(Double(drafts.count)), "action": .string(action),
                    "done": JSONValue(done)]
        default:
            return nil
        }
    }

    func applyDraftEdits(_ g: inout Garment, _ edits: JSONValue) {
        guard case .object(let e) = edits else { return }
        if let v = e["name"]?.stringValue, !v.isEmpty { g.name = v }
        if let v = e["brand"] { g.brand = v.stringValue }
        if let v = e["size"] { g.size = v.stringValue.map { GarmentSize(label: $0) } }
        if let v = e["care"] { g.v3.care = v.stringValue }
        if let v = e["wash_bin"]?.stringValue { g.washBin = v }
        if let v = e["dry_type"]?.stringValue { g.dryType = v }
        if let v = e["owner"]?.stringValue { g.owner = v }
        var d = g.description ?? GarmentDescription()
        if let v = e["type"] { d.type = v.stringValue }
        if let v = e["subtype"] { d.subtype = v.stringValue }
        if let v = e["color"]?.stringValue {
            d.colors = v.split(separator: ",").map { let n = $0.trimmingCharacters(in: .whitespaces); return NamedColor(name: n, hex: Taxonomy.colorHex(n)) }
        }
        if let v = e["material"]?.stringValue { d.material = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        g.description = d
    }

    static let draftNames = ["Grey crew sweater", "Black jeans", "Striped tee", "Linen shirt", "Rain jacket"]

    // MARK: Computations

    /// The phone's wear actions (v0.3.0), as statemachine.py does them.
    func applyWearAction(_ g: inout Garment, _ kind: String) -> String {
        let now = HADate.string(clock())
        switch kind {
        case "wore":
            if !(g.v3.out?.wearLogged ?? false) {
                g.wearCount += 1
                wears[g.id, default: []].append((id: "w-\(g.wearCount)-\(g.id)", at: now, source: "manual"))
            }
            g.lastWorn = now
            g.wornSince = now
            if g.isOut { g.v3.out?.wearLogged = true }
            return "wore"
        default:
            let pile = kind == "out"
            let fromCloset = !g.isOut
            var logged = g.v3.out?.wearLogged ?? false
            if pile, fromCloset {
                g.wearCount += 1
                g.lastWorn = now
                logged = true
            }
            g.state = GarmentState.wearing.rawValue
            g.location = nil
            g.v3.out = OutInfo(since: g.v3.out?.since ?? now, pile: pile, wearLogged: logged)
            return pile ? "pile" : "wearing"
        }
    }

    func stats(for owner: String) -> WardrobeStats {
        let mine = garments.values.filter { $0.owner == owner && $0.isActive && !$0.uniform }
        let since = clock().addingTimeInterval(-90 * 86_400)
        let worn = mine.filter { HADate.parse($0.lastWorn).map { $0 >= since } ?? false }
        let unworn = mine.filter { !worn.contains($0) }
        let priced = mine.compactMap { g in g.v3.costPerWear.map { ($0, g) } }.sorted { $0.0 < $1.0 }
        return WardrobeStats(
            garments: mine.count, worn90d: worn.count, unworn90d: unworn.count,
            worn90dPct: mine.isEmpty ? nil : Int((100 * Double(worn.count) / Double(mine.count)).rounded()),
            unwornIDs: unworn.map(\.id).sorted(), mostWorn: mine.filter { $0.wearCount > 0 }.sorted { $0.wearCount > $1.wearCount }
                .prefix(5).map(\.id),
            bestCostPerWear: priced.prefix(5).map(\.1.id)
        )
    }

    func tryonSummary(for owner: String) -> TryonSummary {
        let mine = tryonRecords.values.filter { $0.owner == owner }
        let listed = mine.filter { ["returning", "returned", "refunded"].contains($0.outcome) }.sorted { ($0.at ?? "") > ($1.at ?? "") }
        let waiting = listed.filter { $0.outcome == "returning" || $0.outcome == "returned" }
        let refunded = listed.filter { $0.outcome == "refunded" }
        var notes: [String: [SizeNote]] = [:]
        for item in mine where item.brand != nil && item.size != nil {
            notes[item.brand!, default: []].append(SizeNote(size: item.size, outcome: item.outcome, reasons: item.reasons, name: item.name))
        }
        return TryonSummary(
            items: listed, triedInStore: mine.filter { $0.outcome == "not_bought" }, count: listed.count,
            waitingRefund: waiting.reduce(0) { $0 + ($1.price ?? 0) },
            refunded: refunded.reduce(0) { $0 + ($1.refund?.amount ?? 0) },
            overdue: listed.filter { $0.isOverdue(now: clock()) }.count, sizeNotes: notes
        )
    }

    /// Two clean garments plus a wildcard that hasn't been worn in a while.
    func suggest(for owner: String, context: String) -> Suggestion {
        let clean = garments.values.filter { $0.owner == owner && $0.isActive && $0.garmentState == .putAway }
            .sorted { $0.name < $1.name }
        var outfits: [Outfit] = []
        idCounterV3 += 1
        if clean.count >= 2 {
            outfits.append(Outfit(id: "o\(idCounterV3)a", garmentIDs: [clean[0].id, clean[1].id], source: "local",
                                  note: "Easy and warm", score: 1.4, styled: clean[0].v3.stylingNotes != nil))
        }
        if let wildcard = clean.sorted(by: { ($0.lastWorn ?? "") < ($1.lastWorn ?? "") }).first(where: { g in
            !outfits.contains { $0.garmentIDs.contains(g.id) }
        }) ?? clean.last {
            outfits.append(Outfit(id: "o\(idCounterV3)b", garmentIDs: [wildcard.id], source: "local", wildcard: true,
                                  note: "Haven't worn in a while", score: 0.8))
        }
        let date = Self.dayFormatter.string(from: clock())
        return Suggestion(owner: owner, date: date, dayType: context == "auto" ? "work" : context, context: context == "auto" ? "work" : context,
                          weather: Weather(temperatureC: 9, condition: "cloudy", warmth: 4, rain: false, highC: 11, lowC: 4,
                                           precipChance: 20, windKmh: 12, layer: true, source: "forecast"),
                          outfits: outfits, generatedAt: HADate.string(clock()),
                          windowLabel: context == "auto" ? "Shift 07:00–19:00 shift length" : "Next 12 hours")
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func listing(for g: Garment) -> Listing {
        let price = g.purchase?.price.map { ($0 * 0.35).rounded() }
        let title = [g.brand, g.name, g.size?.label.map { "size \($0)" }].compactMap { $0 }.joined(separator: " ")
        return Listing(title: title, text: "Gently worn \(g.name.lowercased()). Clean, from a smoke-free home.",
                       price: price, currency: g.purchase?.currency ?? meta.wardrobe.currency, method: "local")
    }

    func preview(url: String?, method: String, owner: String) -> SmartPreview {
        idCounterV3 += 1
        let token = "P\(idCounterV3)"
        let host = url.flatMap { URL(string: $0)?.host() } ?? "photos"
        let duplicates = garments.values.filter { $0.owner == owner && $0.isActive && $0.description?.type == "trousers" }
        let preview = SmartPreview(
            token: token, method: method,
            methodLabel: ["store_data": "Read from store data", "ai_text": "Read by AI from the page",
                          "ai_screenshot": "Read by AI from the screenshot", "ai_photo": "Read by AI from the photos"][method],
            name: method == "ai_photo" ? "Grey crew sweater" : "Ferrosi Pants",
            brand: method == "ai_photo" ? "Uniqlo" : "Outdoor Research",
            size: GarmentSize(label: "M", system: "other"), sizes: method == "store_data" ? ["S", "M", "L"] : [],
            purchase: url.map { PurchaseInfo(store: host, price: 99, currency: "USD", productURL: $0, source: "url") },
            colors: [NamedColor(name: "black", hex: "#1C1B19")], material: ["nylon"], care: "Machine wash cold. Tumble dry low.",
            stylingNotes: url == nil ? nil : "Cuffed at the ankle with a tucked tee",
            styledWith: url == nil ? [] : ["fitted tee", "wide-leg trousers"],
            relatedItems: url == nil ? [] : [
                RelatedItem(name: "Ferrosi Hoodie", url: "https://\(host)/products/ferrosi-hoodie", price: 129, kind: "pairs_with"),
                RelatedItem(name: "Voodoo Pants", url: "https://\(host)/products/voodoo-pants", price: 89, kind: "similar"),
            ],
            duplicates: duplicates.isEmpty ? nil : Duplicates(count: duplicates.count,
                                                               text: "You have \(duplicates.count) black trousers",
                                                               garmentIDs: duplicates.map(\.id)),
            owner: owner, images: [], type: method == "ai_photo" ? "sweater" : "trousers",
            triedBefore: tryonRecords.values.first { $0.owner == owner && $0.brand == "Outdoor Research" }
                .map { TriedBefore(tryonID: $0.id, at: $0.at, size: $0.size, outcome: $0.outcome, reasons: $0.reasons) }
        )
        smartPreviews[token] = preview
        return preview
    }
}

extension JSONValue {
    var doubleValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }
}
