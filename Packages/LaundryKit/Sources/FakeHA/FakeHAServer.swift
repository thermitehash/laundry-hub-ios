import Foundation
import HAClient
import LaundryAPI

/// An in-memory Home Assistant running Laundry Hub v0.2.3, faithful to the
/// API contract (docs/app-api.md): `rev` on every record, tombstones with a
/// retention window, `if_rev` conflicts, member permissions and phone taps.
/// Used by the integration tests and by the app's demo mode.
public actor FakeHAServer {
    /// Jobs run on a thread with a large stack (see BigStackExecutor).
    private let executor = BigStackExecutor(name: "FakeHAServer")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }
    public struct User: Sendable {
        public var token: String
        public var role: Role
        public var owner: String?
        /// HA user id (`auth/current_user`).
        public var id: String
        public var name: String
        public init(token: String, role: Role, owner: String? = nil, id: String? = nil, name: String? = nil) {
            self.token = token
            self.role = role
            self.owner = owner
            self.id = id ?? "user-\(token)"
            self.name = name ?? (role == .admin ? "Admin" : (owner?.replacingOccurrences(of: "person.", with: "").capitalized ?? "Member"))
        }
    }

    // Records
    public internal(set) var garments: [String: Garment] = [:]
    /// v0.3.15: steps that differ from flow.py's current rules (a future server mapping).
    public internal(set) var flowOverrides: [String: String] = [:]
    public func setFlowOverride(_ garmentID: String, _ step: String?) {
        flowOverrides[garmentID] = step
        if let g = garments[garmentID] { garments[garmentID] = bump(g) }
        broadcastChanged()
    }

    /// The server's step for a garment: flow.py's rules, unless overridden.
    func serverFlow(_ g: Garment) -> String? {
        guard g.isActive, !g.isDraft else { return nil }
        if let step = flowOverrides[g.id] { return step }
        return g.isOut ? (isWorn(g) ? Garment.wearingFlow : FlowStep.standby.rawValue) : g.predictedFlow
    }
    public internal(set) var zones: [String: Zone] = [:]
    public internal(set) var unknownTags: [String: UnknownTag] = [:]
    public internal(set) var cards: [String: PurchaseCard] = [:]
    /// v0.3.18: how many times `purchases/reread` ran.
    public internal(set) var rereadCount = 0
    public internal(set) var tombstones: [Tombstone] = []
    public internal(set) var rev = 0
    /// Oldest `since_rev` still answerable; older ones get `{reset: true}`.
    public var minimumRev = 0
    public var meta: SnapshotMeta
    public var apiVersion = 1
    public var integrationVersion = "0.2.5"
    /// v0.2.6 fields; nil = an older server that doesn't send them.
    public var minClient: Int?
    public var apiVersionsSupported: [Int]?
    /// Commands that fail with this error code (unknown-code tests).
    public var forcedErrors: [String: String] = [:]
    var sockets: [UUID: @Sendable () -> Void] = [:]
    public var integrationInstalled = true
    public var capabilities = [Capability.phoneTap, Capability.changes, Capability.ifRev, Capability.urlImport,
                               Capability.aiDescribe, Capability.purchases]
    public internal(set) var photos: [String: Data] = [:]
    public internal(set) var commandLog: [LaundryCommand] = []
    public var refreshTokens: [String: String] = [:]  // refresh → user token
    public var authCodes: [String: String] = [:]      // code → user token
    /// When set, every command fails with this transient error (offline simulation).
    public var failAllCommands = false
    var users: [String: User] = [:]
    var subscribers: [UUID: Subscriber] = [:]
    var idCounter = 0
    var importPreviews: [String: ImportPreview] = [:]
    var lastTapEvent: (String, Bool)?
    /// v0.2.8: wear log per garment, and the pending "Attach tag" link.
    public internal(set) var wears: [String: [(id: String, at: String, source: String)]] = [:]
    // v0.3 state (FakeHAServer+V3.swift)
    var tryonRecords: [String: TryOn] = [:]
    /// v0.3.28: what each person picked to wear today.
    var wearingPicks: [String: WearingPick] = [:]
    var importBlocked = false
    var smartPreviews: [String: SmartPreview] = [:]
    var idCounterV3 = 0
    var pendingLink: (garmentID: String, replace: Bool, expires: Date, owner: String?, by: String?, token: String?)?
    // v0.3.7 / v0.3.8 state (FakeHAServer+Laundry.swift)
    var careRules: [FakeCareRule] = []
    var zoneSettings: [String: [String: JSONValue]] = [:]
    var washer = WasherConfig()
    var washerDevices: [FakeWasherDevice] = [.samsung]
    var loadRecord: FakeLoad?
    // v0.3.9: the machine's remote control switch and pause state, and the
    // power sensors a fallen-back washer can be re-detected with.
    var washerRemoteControl = false
    var washerPaused = false
    var powerSensors: [WasherRedetect.PowerSensor] = [.init(entityID: "sensor.washer_plug_power", name: "Washer plug power")]
    // v0.3.10–v0.3.13: live power sensors (SPAN first), other devices, learned taps.
    var powerMeters: [PowerCandidate] = [
        PowerCandidate(entityID: "sensor.span_panel_laundry_power", name: "Laundry circuit", watts: 3.2, source: "span"),
        PowerCandidate(entityID: "sensor.washer_plug_power", name: "Washer plug power", watts: 0.8, source: "likely"),
        PowerCandidate(entityID: "sensor.fridge_power", name: "Fridge power", watts: 92, source: "other"),
    ]
    var otherDevices: [WasherDevice] = [
        WasherDevice(id: "dev_tv", name: "Living room TV plug", integration: "TP-Link Kasa", rolesFilled: 1, rolesTotal: 19,
                     candidate: false),
        WasherDevice(id: "dev_dishwasher", name: "Dishwasher", integration: "Home Connect", rolesFilled: 3, rolesTotal: 19,
                     candidate: false),
    ]
    var learnedTaps: [String: (garment: String, before: FakeCareRule?, ruleID: String?, previousBin: String)] = [:]
    var lastLearned: CareLearned?
    /// Each member's last unknown phone tap (they may attach only that tag).
    var lastPhoneUnknown: [String: String] = [:]
    let clock: @Sendable () -> Date

    struct Subscriber {
        var id: Int
        var user: User
        var send: @Sendable (String) -> Void
    }

    public init(meta: SnapshotMeta = SnapshotMeta(), clock: @escaping @Sendable () -> Date = { .now }) {
        self.meta = meta
        self.clock = clock
        users["admin-token"] = User(token: "admin-token", role: .admin)
    }

    public func addUser(_ user: User) { users[user.token] = user }
    public func user(for token: String) -> User? { users[token] }

    public func setFailAll(_ value: Bool) { failAllCommands = value }
    /// Core's `get_config` (1.8's address finder reads internal_url/external_url).
    public var haConfig: JSONValue = ["location_name": "Home", "version": "2026.11.0",
                                      "internal_url": .null, "external_url": .null]
    /// Core's `config/entity_registry/list_for_display` (1.16's calendar picker).
    public var entities: JSONValue = [
        ["ei": "calendar.work_shifts", "pl": "google", "en": "Work shifts"],
        ["ei": "calendar.family", "pl": "google", "en": "Family"],
        ["ei": "sensor.outdoor_temperature", "pl": "demo", "en": "Outdoor temperature"],
    ]
    public func setHAConfig(_ value: JSONValue) { haConfig = value }
    /// 0.3.30: `data.units` (nil: an older server).
    public func setWeatherUnits(_ value: WeatherUnits?) { meta.units = value }
    public func setIntegrationVersion(_ value: String) { integrationVersion = value }
    public func setMinClient(_ value: Int?) { minClient = value }
    public func setAPIVersionsSupported(_ value: [Int]?) { apiVersionsSupported = value }
    public func forceError(_ command: String, code: String?) { forcedErrors[command] = code }

    /// An HA update applied while the app is open: new version, announced to subscribers.
    public func announceIntegrationVersion(_ value: String) {
        integrationVersion = value
        broadcast(["integration_version": .string(value), "rev": .number(Double(rev))])
    }

    /// Every open socket dies at once, as when iOS suspends the app and kills them.
    public func dropAllConnections() {
        let drops = Array(sockets.values)
        sockets.removeAll()
        for drop in drops { drop() }
    }

    public var openConnections: Int { sockets.count }
    func registerSocket(_ id: UUID, drop: @escaping @Sendable () -> Void) { sockets[id] = drop }
    func unregisterSocket(_ id: UUID) { sockets[id] = nil }
    public func setCapabilities(_ value: [String]) { capabilities = value }
    public func setAPIVersion(_ value: Int) { apiVersion = value }
    public func setInstalled(_ value: Bool) { integrationInstalled = value }
    public func setMinimumRev(_ value: Int) { minimumRev = value }
    public func setMeta(_ value: SnapshotMeta) { meta = value }
    public func clearLog() { commandLog.removeAll() }
    /// Tests: a garment's name as the server has it.
    public func garmentName(_ id: String) -> String? { garments[id]?.name }
    public func registerCode(_ code: String, token: String) { authCodes[code] = token }

    // MARK: Seeding

    public func seed(zones: [Zone], garments: [Garment], unknownTags: [UnknownTag] = [], cards: [PurchaseCard] = []) {
        for zone in zones { self.zones[zone.id] = bump(zone) }
        for garment in garments { self.garments[garment.id] = bump(garment) }
        for tag in unknownTags { self.unknownTags[tag.uid] = bump(tag) }
        for card in cards { self.cards[card.id] = bump(card) }
    }

    public func setPhoto(_ name: String, data: Data) { photos[name] = data }

    public func seedCards(_ list: [PurchaseCard]) {
        for card in list { cards[card.id] = bump(card) }
    }

    // MARK: Server-side edits (simulate the panel or a station)

    /// Change a garment as another client would (bumps rev, notifies).
    public func externalEdit(_ id: String, _ change: @Sendable (inout Garment) -> Void) {
        guard var garment = garments[id] else { return }
        change(&garment)
        garments[id] = bump(garment)
        broadcastChanged()
    }

    public func externalDelete(_ id: String) {
        guard garments.removeValue(forKey: id) != nil else { return }
        tombstone(id, .garment)
        broadcastChanged()
    }

    /// A tap from a station (`esphome.laundry_tap`).
    public func stationTap(uid: String, station: String) {
        if !garments.values.contains(where: { $0.uids.contains(uid) }),
           let link = pendingLink, link.expires > clock(), var target = garments[link.garmentID] {
            pendingLink = nil
            if link.replace { target.uids = [] }
            target.uids.append(uid)
            garments[target.id] = bump(target)
            broadcastChanged()
            return
        }
        if let garment = garments.values.first(where: { $0.uids.contains(uid) }) {
            let action: String
            if Station.isCloset(station) {
                action = "put_away:\(station)"
            } else {
                action = garment.state == "in_wash" ? "drying:\(garment.dryType)" : "in_wash:\(garment.washBin)"
            }
            _ = try? applyTapAction(garment, action: action, station: station)
        } else {
            recordUnknown(uid: uid, station: station)
        }
    }

    // MARK: Connections

    func attach(_ send: @escaping @Sendable (String) -> Void) -> FakeSession {
        FakeSession(server: self, send: send)
    }

    func addSubscriber(_ key: UUID, id: Int, user: User, send: @escaping @Sendable (String) -> Void) {
        subscribers[key] = Subscriber(id: id, user: user, send: send)
    }

    func removeSubscribers(_ keys: Set<UUID>) {
        for key in keys { subscribers[key] = nil }
    }

    func broadcast(_ event: JSONValue, visibleTo owner: String? = nil) {
        for subscriber in subscribers.values {
            if subscriber.user.role == .member, let owner, subscriber.user.owner != owner { continue }
            let message: JSONValue = ["id": .number(Double(subscriber.id)), "type": "event", "event": event]
            if let data = try? message.data() { subscriber.send(String(decoding: data, as: UTF8.self)) }
        }
    }

    func broadcastChanged() {
        broadcast(["changed": true, "rev": .number(Double(rev))])
    }

    // MARK: Revisions

    func nextRev() -> Int {
        rev += 1
        return rev
    }

    func bump(_ garment: Garment) -> Garment {
        var copy = garment
        copy.rev = nextRev()
        copy.updatedAt = HADate.string(clock())
        copy.missing = isMissing(copy)
        return copy
    }

    func bump(_ zone: Zone) -> Zone {
        var copy = zone
        copy.rev = nextRev()
        return copy
    }

    func bump(_ tag: UnknownTag) -> UnknownTag {
        var copy = tag
        copy.rev = nextRev()
        return copy
    }

    func bump(_ card: PurchaseCard) -> PurchaseCard {
        var copy = card
        copy.rev = nextRev()
        return copy
    }

    func tombstone(_ id: String, _ kind: RecordKind) {
        tombstones.append(Tombstone(id: id, kind: kind, rev: nextRev()))
    }

    func isMissing(_ garment: Garment) -> Bool {
        guard garment.isTagged else { return false }  // v0.2.8: untagged garments are never missing
        let reference = HADate.parse(garment.lastSeen?.time) ?? HADate.parse(garment.created) ?? clock()
        return clock().timeIntervalSince(reference) >= Double(meta.missingAfterDays) * 86_400
    }

    // MARK: Command handling

    struct Failure: Error {
        var code: String
        var message: String
        var current: JSONValue?
        var kind: String?
        var recordID: String?
    }

    /// Bulk `if_revs: {garment_id: rev}` and card `if_rev`.
    func checkIfRevs(_ command: LaundryCommand) throws {
        if let revs = command.params["if_revs"]?.objectValue {
            for (id, value) in revs {
                if let garment = garments[id], let expected = value.intValue, expected != garment.rev {
                    throw Failure(code: "conflict", message: "\(garment.name) changed on Home Assistant",
                                  current: try JSONValue.from(view(garment)), kind: "garment", recordID: id)
                }
            }
        }
        if command.garmentID == nil || command.name.hasPrefix("purchases/"), let cardID = command.cardID, let ifRev = command.ifRev,
           let card = cards[cardID], card.rev != ifRev {
            throw Failure(code: "conflict", message: "That purchase changed on Home Assistant",
                          current: try JSONValue.from(signedCard(card)), kind: "purchase", recordID: cardID)
        }
    }

    func handle(_ command: LaundryCommand, user: User) throws -> JSONValue {
        lastTapEvent = nil
        commandLog.append(command)
        if failAllCommands { throw Failure(code: "unavailable", message: "simulated outage") }
        guard integrationInstalled else {
            throw Failure(code: "unknown_command", message: "Unknown command.")
        }
        if let code = forcedErrors[command.name] { throw Failure(code: code, message: "Forced error \(code)") }
        // Laundry Hub 0.3.16 and older: these writes' schemas don't declare `if_rev`.
        if let rev = command.params["if_rev"], LaundryCommand.revNeedsIfRevAll.contains(command.name),
           !capabilities.contains(Capability.ifRevAll) {
            throw Failure(code: "invalid_format", message: "not a valid option at 'if_rev'. Got \(rev.intValue.map(String.init) ?? "?")")
        }
        let p = command.params
        switch command.name {
        case "hello":
            let clientVersions = Set((p["client_api_versions"]?.arrayValue ?? []).compactMap(\.intValue))
            let serverVersions = Set(apiVersionsSupported ?? [apiVersion])
            let build = p["client_build"]?.intValue
            var reason: String?
            if let minClient, let build, build < minClient {
                reason = "client_too_old"
            } else if clientVersions.isDisjoint(with: serverVersions) {
                reason = (serverVersions.max() ?? 0) > (clientVersions.max() ?? 0) ? "client_too_old" : "server_too_old"
            }
            return ["compatible": .bool(reason == nil), "reason": JSONValue(reason),
                    "api_version": .number(Double(serverVersions.intersection(clientVersions).max() ?? apiVersion)),
                    "min_client": JSONValue(minClient.map(Double.init))]
        case "api_info":
            var info: [String: JSONValue] = [
                "api_version": .number(Double(apiVersion)),
                "integration_version": .string(integrationVersion),
                "wardrobe_enabled": .bool(meta.wardrobe.enabled),
                "capabilities": JSONValue(capabilities),
                "role": .string(user.role.rawValue),
                "owner": JSONValue(user.owner),
                "app_access": "household",
                "rev": .number(Double(rev)),
            ]
            if let minClient { info["min_client"] = .number(Double(minClient)) }
            if let apiVersionsSupported { info["api_versions_supported"] = .array(apiVersionsSupported.map { .number(Double($0)) }) }
            return .object(info)
        case "data": return try snapshotJSON(for: user)
        case "garment/list":
            // v0.3.15: the caller's own active garments (admins too), sorted by name, in one step or all.
            try requireCapability(Capability.flow)
            let state = p["state"]?.stringValue
            guard state == nil || FlowStep(rawValue: state!) != nil || state == "untracked" else {
                throw Failure(code: "invalid_format", message: "Unknown state \(state!)")
            }
            let mine = garments.values.filter { $0.owner != nil && $0.owner == user.owner && $0.isActive && !$0.isDraft }
            let list = mine.filter { g in
                guard let state else { return true }
                return serverFlow(g) == state
            }.sorted { $0.name.lowercased() < $1.name.lowercased() }.map(view)
            return ["state": state.map(JSONValue.string) ?? .null, "garments": try JSONValue.from(list),
                    "flow": try JSONValue.from(FlowCounts(garments: mine.map(view)))]
        case "changes": return try changesJSON(since: p["since_rev"]?.intValue ?? 0, for: user)
        case "tap": return try tap(p, user: user)
        case "photo/url":
            let garment = try visibleGarment(p, user)
            let name = p["filename"]?.stringValue ?? ""
            guard garment.photos.contains(name) else { throw Failure(code: "unknown_photo", message: "No such photo") }
            let file = p["size"]?.stringValue == "full" ? name : thumbName(name)
            return ["url": .string(signed(file)), "expires_in": 86400]
        default:
            break
        }

        // Policy check (access.py): one table for every command.
        let permissions = Permissions(role: user.role, owner: user.owner, capabilities: capabilities,
                                      wardrobeEnabled: meta.wardrobe.enabled)
        let target = command.garmentID.flatMap { garments[$0] }
        let allowed = Policy.of(command.name) == .assigned
            ? permissions.allows(command, card: command.cardID.flatMap { cards[$0] })
                && (user.role == .admin || command.garmentID == nil || target.map { canSee($0, user) } ?? false)
            : permissions.allows(command, garment: target)
        guard allowed else {
            throw Failure(code: "unauthorized", message: "Unauthorized")
        }
        try checkIfRevs(command)

        // Everything below writes.
        switch command.name {
        case "garment/create":
            // Admins: anything. Members (policy checked above): for themselves, owner forced.
            let uid = p["uid"]?.stringValue ?? ""
            if uid.isEmpty {
                guard capabilities.contains(Capability.untaggedGarments) else {
                    throw Failure(code: "invalid_format", message: "A tag is required")
                }
                if p["location"]?.stringValue?.isEmpty == false {
                    throw Failure(code: "untagged_location", message: "A garment without a tag can't have a location")
                }
            } else if garments.values.contains(where: { $0.uids.contains(uid) }) {
                throw Failure(code: "duplicate_uid", message: "Tag \(uid) already belongs to a garment")
            }
            let location = uid.isEmpty ? nil : p["location"]?.stringValue
            idCounter += 1
            var garment = Garment(
                id: "g\(rev + 1000 + idCounter)", uids: uid.isEmpty ? [] : [uid], name: p["name"]?.stringValue ?? "Garment",
                owner: user.role == .member ? user.owner : p["owner"]?.stringValue, washBin: p["wash_bin"]?.stringValue ?? "",
                dryType: p["dry_type"]?.stringValue ?? "", notes: p["notes"]?.stringValue ?? "",
                created: HADate.string(clock())
            )
            if let location, !location.isEmpty {
                guard isKnownCloset(location) || location == "in_wash" || location == "drying" else {
                    throw Failure(code: "invalid_location", message: "Invalid location: \(location)")
                }
                garment.state = Station.isCloset(location) ? "put_away" : location
                garment.location = Station.isCloset(location) ? location : Station.laundry
            }
            if uid.isEmpty {
                garment.state = GarmentState.putAway.rawValue
                garment.location = nil
                garment.stateSource = "manual"
                garment.stateConfidence = 0.5
            }
            garment.needsReview = meta.wardrobe.enabled
            garment = bump(garment)
            garments[garment.id] = garment
            if unknownTags.removeValue(forKey: uid) != nil { tombstone(uid, .unknownTag) }
            broadcastChanged()
            return try JSONValue.from(view(garment))

        case "garment/manual_state":
            var garment = try writableGarment(p, user)
            guard !garment.isTagged else { throw Failure(code: "garment_has_tag", message: "Tagged garments follow their taps") }
            let closet = p["closet"]?.stringValue
            if let closet {
                // v0.3.19 (manage_closets): put away in a named closet.
                try requireCapability(Capability.manageClosets)
                guard p["action"]?.stringValue == "put_away" else { throw Failure(code: "invalid_action", message: "Only put_away takes a closet") }
                guard isKnownCloset(closet) else { throw Failure(code: "invalid_location", message: "Unknown closet") }
            }
            garment.state = p["action"]?.stringValue == "to_laundry" ? GarmentState.inWash.rawValue : GarmentState.putAway.rawValue
            garment.location = closet
            if closet == nil, p["action"]?.stringValue == "put_away", capabilities.contains(Capability.cleanToCloset) {
                garment.location = defaultCloset(for: garment.owner)  // v0.3.21
            }
            garment.v3.out = nil  // v0.3.20: ends a standby outing
            garment.stateSource = "manual"
            garment.stateUpdated = HADate.string(clock())
            garment.stateConfidence = 1
            garment.wornSince = nil
            return try save(garment)

        case "garment/wear":
            guard capabilities.contains(Capability.wearLog) else { throw Failure(code: "unknown_command", message: "Unknown command.") }
            var garment = try writableGarment(p, user)
            idCounter += 1
            let entry = (id: "w\(idCounter)", at: HADate.string(clock()), source: "manual")
            wears[garment.id, default: []].append(entry)
            garment.wearCount += 1  // seeded garments may have older wears not in this log
            garment.lastWorn = entry.at
            garment.wornSince = entry.at
            let saved = try save(garment)
            return ["wear": ["id": .string(entry.id), "at": .string(entry.at), "source": "manual"], "garment": saved]

        case "garment/wear_undo":
            var garment = try writableGarment(p, user)
            let wearID = p["wear_id"]?.stringValue ?? ""
            guard let index = wears[garment.id]?.firstIndex(where: { $0.id == wearID && $0.source == "manual" }) else {
                throw Failure(code: "unknown_wear", message: "That wear isn't in the log")
            }
            let previousLastWorn = garment.lastWorn
            wears[garment.id]?.remove(at: index)
            garment.wearCount = max(0, garment.wearCount - 1)
            garment.lastWorn = wears[garment.id]?.last?.at ?? (garment.wearCount > 0 ? previousLastWorn : nil)
            if garment.wearCount == 0 { garment.wornSince = nil }
            return try save(garment)

        case "garment/attach_tag":
            guard capabilities.contains(Capability.untaggedGarments) else { throw Failure(code: "unknown_command", message: "Unknown command.") }
            var garment = try writableGarment(p, user)
            let replace = p["replace"]?.boolValue ?? false
            guard let uid = p["uid"]?.stringValue, !uid.isEmpty else {
                // v0.3.0: one session at a time; someone else's open session refuses a second.
                if let link = pendingLink, link.expires > clock(), let token = link.token, token != user.token {
                    let seconds = Int(link.expires.timeIntervalSince(clock()).rounded(.up))
                    let name = link.by ?? "Someone"
                    throw Failure(code: "link_busy", message: "\(name) is linking a tag — try again in \(seconds)s")
                }
                let expires = clock().addingTimeInterval(120)
                pendingLink = (garment.id, replace, expires, user.role == .member ? user.owner : nil, user.name, user.token)
                broadcastChanged()
                return ["linked": false, "waiting_until": .string(HADate.string(expires)), "by": .string(user.name)]
            }
            if var other = garments.values.first(where: { $0.uids.contains(uid) && $0.id != garment.id }) {
                guard p["move"]?.boolValue == true else {
                    throw Failure(code: "tag_in_use", message: "That tag is on \(other.name)")
                }
                if user.role == .member, !canSee(other, user) { throw Failure(code: "unauthorized", message: "Unauthorized") }
                other.uids.removeAll { $0 == uid }
                if !other.isTagged { other.location = nil }
                garments[other.id] = bump(other)
            } else if user.role == .member, lastPhoneUnknown[user.token] != uid, !garment.uids.contains(uid) {
                throw Failure(code: "tag_not_yours", message: "Tap that tag with your phone first")
            }
            if replace { garment.uids = [] }
            if !garment.uids.contains(uid) { garment.uids.append(uid) }
            if unknownTags.removeValue(forKey: uid) != nil { tombstone(uid, .unknownTag) }
            return ["linked": true, "garment": try save(garment)]

        case "garment/attach_cancel":
            let garment = try visibleGarment(p, user)
            if pendingLink?.garmentID == garment.id { pendingLink = nil; broadcastChanged() }
            return [:]

        case "garment/remove_tag":
            var garment = try writableGarment(p, user)
            if let uid = p["uid"]?.stringValue, !uid.isEmpty { garment.uids.removeAll { $0 == uid } } else { garment.uids = [] }
            if !garment.isTagged {
                garment.location = nil
                garment.stateSource = "manual"
            }
            return try save(garment)

        case "unknown/link_candidates":
            let candidates = garments.values
                .filter { !$0.isTagged && $0.isActive && canSee($0, user) }
                .sorted { a, b in
                    let aMine = user.owner != nil && a.owner == user.owner, bMine = user.owner != nil && b.owner == user.owner
                    return aMine != bMine ? aMine : a.created > b.created
                }
            return ["garments": try JSONValue.from(candidates.map(view))]

        case "garment/update":
            var garment = try writableGarment(p, user)
            for key in ["owner", "wash_bin", "dry_type", "add_uid", "remove_uid"] where p[key] != nil {
                try requireAdmin(user)
            }
            if let name = p["name"]?.stringValue {
                guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw Failure(code: "invalid_name", message: "Name can't be empty")
                }
                garment.name = name
            }
            if p["notes"] != nil { garment.notes = p["notes"]?.stringValue ?? "" }
            if p["owner"] != nil { garment.owner = p["owner"]?.stringValue }
            if let bin = p["wash_bin"]?.stringValue { garment.washBin = bin }
            if let dry = p["dry_type"]?.stringValue { garment.dryType = dry }
            if let uid = p["add_uid"]?.stringValue, !garment.uids.contains(uid) { garment.uids.append(uid) }
            if let uid = p["remove_uid"]?.stringValue {
                guard garment.uids.count > 1 else { throw Failure(code: "invalid_uid", message: "Tag \(uid) is the garment's only tag") }
                garment.uids.removeAll { $0 == uid }
            }
            return try save(garment)

        case "garment/delete":
            try requireAdmin(user)
            let garment = try writableGarment(p, user)
            garments[garment.id] = nil
            tombstone(garment.id, .garment)
            broadcastChanged()
            return ["garment_id": .string(garment.id)]

        case "garment/set_location":
            try requireAdmin(user)
            var garment = try writableGarment(p, user)
            let location = p["location"]?.stringValue ?? ""
            if isKnownCloset(location) {
                garment.state = "put_away"
                garment.location = location
            } else if location == "in_wash" || location == "drying" {
                garment.state = location
                garment.location = Station.laundry
            } else {
                throw Failure(code: "invalid_location", message: "Invalid location: \(location)")
            }
            garment.lastSeen = LastSeen(time: HADate.string(clock()), station: nil)
            return try save(garment)

        case "reassign":
            try requireAdmin(user)
            let field = p["field"]?.stringValue ?? ""
            let to = p["to"]?.stringValue ?? ""
            let ids = p["garment_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            var moved = 0
            for id in ids {
                guard var garment = garments[id] else { continue }
                if field == "wash_bin" { garment.washBin = to } else { garment.dryType = to }
                garments[id] = bump(garment)
                moved += 1
            }
            broadcastChanged()
            return ["moved": .number(Double(moved))]

        case "garment/wardrobe":
            var garment = try writableGarment(p, user)
            for key in ["brand", "purchase", "uniform"] where p[key] != nil { try requireAdmin(user) }
            if p["brand"] != nil { garment.brand = p["brand"]?.stringValue }
            if let size = p["size"] { garment.size = size.isNull ? nil : try size.decode(GarmentSize.self) }
            if let purchase = p["purchase"] { garment.purchase = purchase.isNull ? nil : try purchase.decode(PurchaseInfo.self) }
            if let wearFor = p["wear_for"]?.stringValue { garment.wearFor = wearFor }
            if let uniform = p["uniform"]?.boolValue { garment.uniform = uniform }
            return try save(garment)

        case "garment/describe_fields":
            var garment = try writableGarment(p, user)
            var description = garment.description ?? GarmentDescription()
            for (field, value) in p["fields"]?.objectValue ?? [:] {
                description.set(field, value)
                garment.descriptionProvenance[field] = "user"
            }
            garment.description = description
            garment.needsReview = needsReview(garment)
            return try save(garment)

        case "garment/reset_field":
            var garment = try writableGarment(p, user)
            let field = p["field"]?.stringValue ?? ""
            var description = garment.description ?? GarmentDescription()
            description.set(field, garment.descriptionAI[field] ?? .null)
            garment.description = description
            garment.descriptionProvenance[field] = "ai"
            return try save(garment)

        case "garment/describe":
            var garment = try writableGarment(p, user)
            guard capabilities.contains(Capability.aiDescribe) else {
                throw Failure(code: "ai_not_configured", message: "Choose an AI Task entity first")
            }
            guard !garment.photos.isEmpty else { throw Failure(code: "no_photos", message: "Add a photo first") }
            var description = garment.description ?? GarmentDescription()
            let ai: [String: JSONValue] = ["type": "top", "pattern": "solid", "formality": 2, "warmth": 3,
                                           "summary": "A comfortable everyday piece."]
            for (field, value) in ai where !garment.isLocked(field) {
                description.set(field, value)
                garment.descriptionProvenance[field] = "ai"
                garment.descriptionConfidence[field] = 0.9
            }
            garment.descriptionAI.merge(ai) { _, new in new }
            garment.description = description
            garment.descriptionModel = "ai_task.demo"
            garment.descriptionUpdated = HADate.string(clock())
            garment.needsReview = needsReview(garment)
            return try save(garment)

        case "garment/set_field":
            try requireAdmin(user)
            let ids = p["garment_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let field = p["field"]?.stringValue ?? ""
            let value = p["value"] ?? .null
            var updated = 0
            for id in ids {
                guard var garment = garments[id] else { continue }
                switch field {
                case "owner": garment.owner = value.stringValue
                case "wear_for": garment.wearFor = value.stringValue ?? "any"
                case "uniform": garment.uniform = value.boolValue ?? false
                default:
                    var description = garment.description ?? GarmentDescription()
                    description.set(field, value)
                    garment.description = description
                    garment.descriptionProvenance[field] = "user"
                }
                garments[id] = bump(garment)
                updated += 1
            }
            broadcastChanged()
            return ["updated": .number(Double(updated))]

        case "photo/remove":
            var garment = try writableGarment(p, user)
            garment.photos.removeAll { $0 == p["photo"]?.stringValue }
            return try save(garment)

        case "photo/reorder":
            var garment = try writableGarment(p, user)
            let order = p["photos"]?.arrayValue?.compactMap(\.stringValue) ?? []
            guard Set(order) == Set(garment.photos) else { throw Failure(code: "invalid_photos", message: "Photos don't match") }
            garment.photos = order
            return try save(garment)

        case "import_product_url":
            try requireAdmin(user)
            idCounter += 1
            let preview = ImportPreview(
                token: "imp\(idCounter)", name: "Merino crew sweater", brand: "Northfold",
                size: GarmentSize(label: "M", system: "other"),
                purchase: PurchaseInfo(store: "Northfold", price: 89, currency: "USD",
                                       productURL: p["url"]?.stringValue, source: "url"),
                colors: [NamedColor(name: "navy", hex: "#1E2A5A")], material: ["wool"],
                productTitle: "Merino crew sweater", images: []
            )
            importPreviews[preview.token] = preview
            return try JSONValue.from(preview)

        case "import/apply":
            var garment = try writableGarment(p, user)
            guard let preview = importPreviews[p["token"]?.stringValue ?? ""] else {
                throw Failure(code: "import_expired", message: "That preview expired. Import the link again.")
            }
            let fields = p["fields"]?.arrayValue?.compactMap(\.stringValue) ?? preview.availableFields
            if fields.contains("name"), let name = preview.name { garment.name = name }
            if fields.contains("brand") { garment.brand = preview.brand }
            if fields.contains("size") { garment.size = preview.size }
            if fields.contains("purchase") { garment.purchase = preview.purchase }
            var description = garment.description ?? GarmentDescription()
            if fields.contains("colors") { description.colors = preview.colors }
            if fields.contains("material") { description.material = preview.material }
            garment.description = description
            return try save(garment)

        case "unknown/dismiss":
            try requireAdmin(user)
            let uid = p["uid"]?.stringValue ?? ""
            if unknownTags.removeValue(forKey: uid) != nil { tombstone(uid, .unknownTag) }
            broadcastChanged()
            return .null

        case "zone/flash":
            try requireAdmin(user)
            return ["flashed": .bool(zones[p["zone_id"]?.stringValue ?? ""]?.lightEntity != nil)]

        case "owner/update":
            try requireAdmin(user)
            let settings = OwnerSettings(workLabel: p["work_label"]?.stringValue ?? "Work")
            meta.owners[p["owner"]?.stringValue ?? ""] = settings
            broadcastChanged()
            return try JSONValue.from(settings)

        case "purchases/suggest":
            try requireAdmin(user)
            return ["cards": try JSONValue.from(cards.values.filter(\.isWaiting).sorted { $0.id < $1.id })]

        case "purchases/match":
            guard var card = cards[p["card_id"]?.stringValue ?? ""] else { throw Failure(code: "not_found", message: "That purchase is gone") }
            var garment = try visibleGarment(p, user)  // `if_rev` is the card's (checked above)
            // v0.2.6: `units` of the remaining ones (default all); waiting until none remain.
            let remaining = card.unmatchedUnits
            let units = min(max(1, p["units"]?.intValue ?? remaining), max(1, remaining))
            if let index = card.matches.firstIndex(where: { $0.garmentID == garment.id }) {
                card.matches[index].units += units
            } else {
                card.matches.append(PurchaseMatch(garmentID: garment.id, units: units))
            }
            card.garmentID = card.matches.first?.garmentID
            card.remaining = max(0, card.units - card.matchedUnits - card.dismissedUnits)
            garment.brand = garment.brand ?? card.brand
            garment.purchase = PurchaseInfo(store: card.store, purchasedOn: card.orderDate, price: card.unitPrice,
                                            currency: card.currency, productURL: card.productURL,
                                            orderRef: card.orderRef, source: "email")
            if card.remaining == 0 {
                card.status = "matched"
                card.statusChanged = HADate.string(clock())
            }
            cards[card.id] = bump(card)
            return try save(garment)

        case "purchases/dismiss":
            guard var card = cards[p["card_id"]?.stringValue ?? ""] else { throw Failure(code: "not_found", message: "That purchase is gone") }
            card.dismissedUnits += card.unmatchedUnits
            card.remaining = 0
            card.status = p["not_clothing"]?.boolValue == true ? "not_clothing" : "dismissed"
            card.statusChanged = HADate.string(clock())
            card = bump(card)
            cards[card.id] = card
            broadcastChanged()
            return try JSONValue.from(signedCard(card))

        case "purchases/restore":
            try requireAdmin(user)
            guard var card = cards[p["card_id"]?.stringValue ?? ""] else { throw Failure(code: "not_found", message: "That purchase is gone") }
            card.status = "new"
            card.statusChanged = HADate.string(clock())
            card = bump(card)
            cards[card.id] = card
            broadcastChanged()
            return try JSONValue.from(card)

        case "purchases/uniform":
            try requireAdmin(user)
            let key = p["store_key"]?.stringValue ?? ""
            var count = 0
            if p["accept"]?.boolValue ?? true {
                for card in cards.values where card.status == "matched" && card.storeKey == key {
                    if var garment = card.garmentID.flatMap({ garments[$0] }), !garment.uniform {
                        garment.uniform = true
                        garment.wearFor = "work"
                        garments[garment.id] = bump(garment)
                        count += 1
                    }
                }
            }
            meta.purchases?.uniformOffers.removeAll { $0.storeKey == key }
            broadcastChanged()
            return ["updated": .number(Double(count))]

        case "purchases/set_quantity":
            try requireAdmin(user)
            guard var card = cards[p["card_id"]?.stringValue ?? ""] else { throw Failure(code: "not_found", message: "That purchase is gone") }
            if let quantity = p["quantity"]?.intValue {
                guard quantity >= max(1, card.matchedUnits) else { throw Failure(code: "quantity_too_low", message: "Fewer than the matched units") }
                card.quantity = min(999, quantity)
                card.quantityLocked = true
            } else {
                card.quantityLocked = false
                card.quantity = max(1, card.history.reduce(0) { $0 + ($1.quantity ?? 1) })
            }
            card.remaining = max(0, card.units - card.matchedUnits - card.dismissedUnits)
            card = bump(card)
            cards[card.id] = card
            broadcastChanged()
            return try JSONValue.from(signedCard(card))

        case "purchases/split":
            try requireAdmin(user)
            guard var card = cards[p["card_id"]?.stringValue ?? ""] else { throw Failure(code: "not_found", message: "That purchase is gone") }
            let purchaseID = p["purchase_id"]?.stringValue ?? ""
            guard card.history.count > 1, card.matches.isEmpty,
                  let line = card.history.first(where: { $0.id == purchaseID }) else {
                throw Failure(code: "cannot_split", message: "That purchase can't be split off")
            }
            card.history.removeAll { $0.id == purchaseID }
            card.quantity = max(1, card.units - (line.quantity ?? 1))
            var twin = card
            idCounter += 1
            twin.id = "\(card.id)-split\(idCounter)"
            twin.history = [line]
            twin.quantity = line.quantity ?? 1
            twin.orderRef = line.orderRef
            twin.orderDate = line.orderDate
            twin.unitPrice = line.unitPrice ?? card.unitPrice
            twin.quantityLocked = false
            card.remaining = card.units
            twin.remaining = twin.units
            card = bump(card)
            twin = bump(twin)
            cards[card.id] = card
            cards[twin.id] = twin
            broadcastChanged()
            return ["card": try JSONValue.from(signedCard(card)), "new_card": try JSONValue.from(signedCard(twin))]

        case "purchases/merge":
            try requireAdmin(user)
            guard var first = cards[p["card_id"]?.stringValue ?? ""], var second = cards[p["other_id"]?.stringValue ?? ""],
                  first.id != second.id else { throw Failure(code: "not_found", message: "That purchase is gone") }
            guard first.status != "matched", second.status != "matched" else {
                throw Failure(code: "cannot_merge", message: "Matched purchases can't be merged")
            }
            // The server keeps the fuller card.
            if second.history.count > first.history.count { swap(&first, &second) }
            first.history += second.history
            first.quantity = first.units + second.units
            first.matches += second.matches
            first.remaining = max(0, first.units - first.matchedUnits - first.dismissedUnits)
            cards[second.id] = nil
            tombstone(second.id, .purchaseCard)
            first = bump(first)
            cards[first.id] = first
            broadcastChanged()
            return try JSONValue.from(signedCard(first))

        case "purchases/assign":
            try requireAdmin(user)
            var ids = (p["card_ids"]?.arrayValue ?? []).compactMap(\.stringValue)
            if let one = p["card_id"]?.stringValue { ids.append(one) }
            let owner = p["owner"]?.stringValue
            if let owner, !meta.persons.contains(where: { $0.entityID == owner }) {
                throw Failure(code: "invalid_owner", message: "Unknown person")
            }
            var updated: [PurchaseCard] = []
            for id in ids {
                guard var card = cards[id] else { continue }
                card.owner = owner
                card = bump(card)
                cards[id] = card
                updated.append(signedCard(card))
            }
            broadcastChanged()
            return ["cards": try JSONValue.from(updated)]

        case "purchases/cleanup_seen":
            try requireAdmin(user)
            meta.purchases?.cleanup = [:]
            broadcastChanged()
            return .null

        case "purchases/check":
            try requireAdmin(user)
            meta.purchases?.lastCheck = HADate.string(clock())
            return ["new_cards": 0, "updated_cards": 0]

        default:
            if let answer = try handleV3(command, user: user) { return answer }
            throw Failure(code: "unknown_command", message: "Unknown command.")
        }
    }

    // MARK: Helpers

    func requireAdmin(_ user: User) throws {
        guard user.role == .admin else { throw Failure(code: "unauthorized", message: "Unauthorized") }
    }

    func canSee(_ garment: Garment, _ user: User) -> Bool {
        user.role == .admin || (user.owner != nil && garment.owner == user.owner)
    }

    func visibleGarment(_ p: [String: JSONValue], _ user: User) throws -> Garment {
        guard let id = p["garment_id"]?.stringValue,
              let garment = garments[id] ?? garments.values.first(where: { $0.name == id })
        else { throw Failure(code: "garment_not_found", message: "Garment not found") }
        guard canSee(garment, user) else { throw Failure(code: "unauthorized", message: "Unauthorized") }
        return garment
    }

    /// Visible, and `if_rev` (when sent) still matches.
    func writableGarment(_ p: [String: JSONValue], _ user: User) throws -> Garment {
        let garment = try visibleGarment(p, user)
        if let ifRev = p["if_rev"]?.intValue, ifRev != garment.rev {
            throw Failure(code: "conflict", message: "\(garment.name) changed on Home Assistant",
                          current: try JSONValue.from(view(garment)), kind: "garment", recordID: garment.id)
        }
        return garment
    }

    func save(_ garment: Garment) throws -> JSONValue {
        let saved = bump(garment)
        garments[saved.id] = saved
        broadcastChanged()
        return try JSONValue.from(view(saved))
    }

    func needsReview(_ garment: Garment) -> Bool {
        guard let d = garment.description else { return true }
        return d.type == nil || d.colors?.isEmpty != false
    }

    func thumbName(_ name: String) -> String {
        let stem = name.split(separator: ".").dropLast().joined(separator: ".")
        return "\(stem).thumb.jpg"
    }

    /// review.values_of, for the demo: description, size and care symbols as the pickers hold them.
    static func structuredValues(_ g: Garment) -> StructuredValues {
        let vocab = DemoVocabulary.vocabulary
        let kinds = Set(vocab?.kinds.map(\.key) ?? [])
        let families = vocab?.colors.families ?? []
        let d = g.description
        var values = StructuredValues()
        values.kind = d?.type.flatMap { kinds.contains($0) ? $0 : nil }
        values.colors = (d?.colors ?? []).compactMap { color -> ReviewColor? in
            if families.contains(where: { $0.key == color.name }) { return ReviewColor(family: color.name) }
            guard let family = families.first(where: { $0.shades.contains { $0.key == color.name } }) else { return nil }
            return ReviewColor(family: family.key, shade: color.name)
        }
        values.pattern = d?.pattern
        if let kind = vocab?.kinds.first(where: { $0.key == values.kind }) {
            let rows = ["sleeve_length": d?.sleeveLength, "neckline": d?.neckline, "length": d?.length, "fit": d?.fit, "rise": d?.rise]
            for row in kind.shape {
                if let value = rows[row.key] ?? nil, row.choices.contains(where: { $0.value == value }) { values.shape[row.key] = value }
            }
        }
        values.materials = (d?.material ?? []).map { ReviewMaterial(name: $0) }
        if let size = g.size, let label = size.label {
            let letters = Set(vocab?.size.letters.map(\.value) ?? [])
            let parts = label.lowercased().split(separator: "x").compactMap { Int($0) }
            if letters.contains(label) {
                values.size = ReviewSize(system: "letter", label: label,
                                         length: size.length ?? (["petite", "tall"].contains(size.cut ?? "") ? size.cut : nil))
            } else if parts.count == 2 {
                values.size = ReviewSize(system: "waist-inseam", waist: parts[0], inseam: parts[1])
            } else {
                values.size = ReviewSize(system: "other", label: label)
            }
        }
        values.careSymbols = g.v3.labelDetails?.careSymbols ?? []
        return values
    }

    func signed(_ name: String) -> String { "/api/laundry_hub/photos/\(name)?authSig=fake" }

    func view(_ garment: Garment) -> Garment {
        var copy = garment
        if capabilities.contains(Capability.flow) {
            // v0.3.15 (flow.py): the step, `untracked`, or null when archived.
            copy.v3.flow = serverFlow(garment)
            copy.v3.toPutAway = garment.predictedToPutAway
            // v0.3.31: `out.pile` says the same as the step.
            if capabilities.contains(Capability.flowWearing), garment.isOut, garment.v3.out != nil {
                copy.v3.out?.pile = !isWorn(garment)
            }
        }
        copy.missing = isMissing(garment)
        // v0.3.29 (garment_structured): what the review's pickers open with (review.values_of).
        if capabilities.contains(Capability.garmentStructured), copy.v3.structured == nil {
            copy.v3.structured = Self.structuredValues(garment)
        }
        copy.photoURLs = garment.photos.map { PhotoURL(name: $0, full: signed($0), thumb: signed(thumbName($0))) }
        return copy
    }

    func assignedTo(_ user: User) -> [PurchaseCard] {
        guard capabilities.contains(Capability.purchaseAssign), let owner = user.owner else { return [] }
        return cards.values.filter { $0.owner == owner }.sorted { $0.id < $1.id }.map(signedCard)
    }

    func signedCard(_ card: PurchaseCard) -> PurchaseCard {
        var copy = card
        copy.remaining = max(0, card.units - card.matchedUnits - card.dismissedUnits)
        if card.history.isEmpty {
            copy.history = [PurchaseEntry(id: "h-\(card.id)", orderRef: card.orderRef, orderDate: card.orderDate, store: card.store,
                                          unitPrice: card.unitPrice, currency: card.currency, quantity: card.units)]
        }
        copy.photoURLs = card.photos.map { PhotoURL(name: $0, full: signed($0), thumb: signed(thumbName($0))) }
        // v0.3.16: `order_key` and `review_fields` (the next unit's prefill); older servers send neither.
        if capabilities.contains(Capability.purchasePrefill) {
            copy.orderKey = card.orderKey ?? card.storeKey.flatMap { store in card.orderRef.map { "\(store):\($0)" } }
            copy.reviewFields = card.isWaiting ? reviewFields(card, owner: card.owner) : nil
        } else {
            copy.orderKey = nil
            copy.reviewFields = nil
        }
        // v0.3.18: the pickers' prefill and suggestions.
        copy.reviewStructured = card.isWaiting ? structuredReview(card, owner: card.owner) : nil
        return copy
    }

    func snapshotJSON(for user: User) throws -> JSONValue {
        if capabilities.contains(Capability.manageClosets) { _ = closetRecords() }  // seed before reading rev
        let visible = garments.values.filter { canSee($0, user) && !$0.isDraft }.sorted { $0.id < $1.id }.map(view)
        var meta = meta
        if user.role == .admin, var purchases = meta.purchases {
            purchases.cards = cards.values.filter(\.isWaiting).sorted { $0.id < $1.id }.map(signedCard)
            purchases.archived = cards.values.filter(\.isArchived).sorted { $0.id < $1.id }.map(signedCard)
            purchases.newCards = purchases.cards.count
            meta.purchases = purchases
        } else if user.role == .member {
            let own = Set(visible.map(\.id))
            meta.purchases = meta.purchases.map { status in
                // v0.2.6: `cards` are the waiting cards assigned to them, `archived` theirs, `mine` matched.
                PurchasesInfo(connected: status.connected,
                              cards: assignedTo(user).filter(\.isWaiting),
                              archived: assignedTo(user).filter(\.isArchived),
                              mine: cards.values.filter { $0.status == "matched"
                                  && (own.contains($0.garmentID ?? "") || ($0.owner != nil && $0.owner == user.owner)) }
                                  .sorted { $0.id < $1.id }.map(signedCard))
            }
            meta.owners = meta.owners.filter { $0.key == user.owner }
            meta.lastUnknown = nil
        }
        meta.role = user.role
        if let link = pendingLink, link.expires > clock() {
            // Members see someone else's session without the garment (v0.3.0).
            let own = user.role == .admin || link.token == user.token || (link.owner != nil && link.owner == user.owner)
            meta.link = TagLinkWait(garmentID: own ? link.garmentID : nil, replace: own && link.replace,
                                    expires: HADate.string(link.expires), by: link.by)
        } else {
            meta.link = nil
        }
        decorateV3(&meta, for: user)
        decorateLaundry(&meta, for: user)
        decorateV039(&meta, for: user)
        // v0.3.18: every choice the review's pickers offer.
        meta.reviewVocabulary = capabilities.contains(Capability.structuredReview) ? DemoVocabulary.vocabulary : nil
        // v0.3.15 `data.flow`: the requesting user's own garments; null without a person.
        if capabilities.contains(Capability.flow) {
            meta.flow = user.owner.map { me in FlowCounts(garments: garments.values.filter { $0.owner == me }.map(view)) }
        }
        let snapshot = Snapshot(
            rev: rev, garments: visible,
            washBins: zones.values.filter { $0.type == ZoneType.washBin }.sorted { $0.order < $1.order }.map(zoneView),
            dryTypes: zones.values.filter { $0.type == ZoneType.dryType }.sorted { $0.order < $1.order }.map(zoneView),
            closets: capabilities.contains(Capability.manageClosets) ? closetViews() : [],
            unknownTags: user.role == .admin ? unknownTags.values.sorted { ($0.lastSeen ?? "") > ($1.lastSeen ?? "") } : [],
            meta: meta
        )
        return try JSONValue.from(snapshot)
    }

    func changesJSON(since: Int, for user: User) throws -> JSONValue {
        if capabilities.contains(Capability.manageClosets) { _ = closetRecords() }  // seed before reading rev
        if since < minimumRev || since > rev { return ["reset": true, "rev": .number(Double(rev))] }
        let isAdmin = user.role == .admin
        let changes = Changes(
            rev: rev,
            garments: garments.values.filter { ($0.rev ?? 0) > since && canSee($0, user) && !$0.isDraft }.map(view),
            zones: zones.values.filter { ($0.rev ?? 0) > since && $0.type != ZoneType.closet }.map(zoneView)
                + (capabilities.contains(Capability.manageClosets) ? closetViews().filter { ($0.rev ?? 0) > since } : []),
            unknownTags: isAdmin ? unknownTags.values.filter { ($0.rev ?? 0) > since } : [],
            purchaseCards: isAdmin ? cards.values.filter { ($0.rev ?? 0) > since }.map(signedCard)
                : cards.values.filter { ($0.rev ?? 0) > since && capabilities.contains(Capability.purchaseAssign)
                    && $0.owner == user.owner && user.owner != nil }.map(signedCard),
            tombstones: tombstones.filter { $0.rev > since && (isAdmin || $0.kind != .unknownTag) }
                + (isAdmin ? [] : garments.values.filter { ($0.rev ?? 0) > since && !canSee($0, user) }
                    .map { Tombstone(id: $0.id, kind: .garment, rev: $0.rev ?? 0) })
        )
        return try JSONValue.from(changes)
    }

    func availableActions(_ garment: Garment) -> [TapAction] {
        var actions: [TapAction] = []
        for closet in knownClosetIDs() where !(garment.state == "put_away" && garment.location == closet) {
            actions.append(TapAction(id: "put_away:\(closet)"))
        }
        // v0.3.7: while care is a suggestion, every bin is offered (the choice is the answer).
        if garment.v3.careToConfirm, capabilities.contains(Capability.careSuggest) {
            for bin in zones.values.filter({ $0.type == ZoneType.washBin }).sorted(by: { $0.order < $1.order })
            where !(garment.state == "in_wash" && garment.washBin == bin.id) {
                actions.append(TapAction(id: "in_wash:\(bin.id)"))
            }
        } else if garment.state != "in_wash" { actions.append(TapAction(id: "in_wash:\(garment.washBin)")) }
        if garment.state != "drying" { actions.append(TapAction(id: "drying:\(garment.dryType)")) }
        if capabilities.contains(Capability.wearTracking) {
            actions += [TapAction(id: "wore"), TapAction(id: "wearing"), TapAction(id: "out")]
        }
        return actions
    }

    func recordUnknown(uid: String, station: String) {
        let now = HADate.string(clock())
        var tag = unknownTags[uid] ?? UnknownTag(uid: uid, firstSeen: now, count: 0)
        tag.lastSeen = now
        tag.station = station
        tag.count += 1
        unknownTags[uid] = bump(tag)
        meta.lastUnknown = ["uid": .string(uid), "station": .string(station), "time": .string(now)]
        broadcast(["tap": ["event_type": "unknown", "uid": .string(uid), "station": .string(station),
                           "time": .string(now)], "rev": .number(Double(rev))])
        broadcastChanged()
    }

    @discardableResult
    func applyTapAction(_ garment: Garment, action: String, station: String) throws -> Garment {
        var g = garment
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? ""
        let target = parts.count > 1 ? parts[1] : nil
        let event: String
        switch kind {
        case "put_away":
            guard let target, isKnownCloset(target) else { throw Failure(code: "invalid_action", message: "Unknown closet") }
            g.state = "put_away"
            g.location = target
            event = "put_away"
        case "in_wash":
            g.state = "in_wash"
            g.location = Station.laundry
            if g.v3.careToConfirm, capabilities.contains(Capability.careSuggest) {
                // v0.3.7: the first laundry tap answers (phone) or asks (station).
                carePhoneTap(&g, chosenBin: station.hasPrefix("phone:") ? target : nil, previousBin: g.washBin)
            } else if let target, zones[target]?.type == ZoneType.washBin { g.washBin = target }
            g.lastLaundryTap = HADate.string(clock())
            event = "in_wash"
        case "drying":
            g.state = "drying"
            g.location = Station.laundry
            if let target, zones[target]?.type == ZoneType.dryType { g.dryType = target }
            g.lastLaundryTap = HADate.string(clock())
            event = "drying"
        case "wore", "wearing", "out":
            event = applyWearAction(&g, kind)
        default:
            throw Failure(code: "invalid_action", message: "Unknown action \(action)")
        }
        if kind != "wearing", kind != "out", kind != "wore" { g.v3.out = nil }
        let now = HADate.string(clock())
        let isRepeat = g.state == garment.state && g.location == garment.location
        lastTapEvent = (event, isRepeat)
        g.lastSeen = LastSeen(time: now, station: station)
        g.recentTaps = Array((g.recentTaps + [RecentTap(time: now, station: station, event: event, mode: "auto")]).suffix(10))
        g = bump(g)
        garments[g.id] = g
        let zoneName = kind == "in_wash" ? zones[g.washBin]?.name : kind == "drying" ? zones[g.dryType]?.name : nil
        broadcast(["tap": ["event_type": .string(event), "garment_id": .string(g.id), "name": .string(g.name),
                           "uid": JSONValue(g.uids.first), "station": .string(station), "zone": JSONValue(zoneName),
                           "time": .string(now)], "rev": .number(Double(rev))], visibleTo: g.owner)
        broadcastChanged()
        return g
    }

    func tap(_ p: [String: JSONValue], user: User) throws -> JSONValue {
        guard capabilities.contains(Capability.phoneTap) else {
            throw Failure(code: "unknown_command", message: "Unknown command.")
        }
        let uid = p["uid"]?.stringValue ?? ""
        let device = p["device_name"]?.stringValue ?? "iPhone"
        let station = "phone:\(device)"
        lastLearned = nil
        guard let garment = garments.values.first(where: { $0.uids.contains(uid) }) else {
            if p["action"] != nil { throw Failure(code: "tag_not_enrolled", message: "That tag isn't on a garment yet") }
            // v0.2.8: a pending "Attach tag" takes the next unknown tap.
            if let link = pendingLink, link.expires > clock(), var target = garments[link.garmentID],
               user.role == .admin || link.owner == nil || link.owner == user.owner {
                pendingLink = nil
                if link.replace { target.uids = [] }
                target.uids.append(uid)
                let saved = bump(target)
                garments[saved.id] = saved
                broadcastChanged()
                return ["known": true, "linked": true, "uid": .string(uid), "garment": try JSONValue.from(view(saved)),
                        "available_actions": JSONValue(availableActions(saved).map(\.id)), "rev": .number(Double(rev))]
            }
            recordUnknown(uid: uid, station: station)
            lastPhoneUnknown[user.token] = uid
            return ["known": false, "uid": .string(uid), "can_enroll": .bool(user.owner != nil || user.role == .admin),
                    "owner": JSONValue(user.role == .member ? user.owner : nil), "rev": .number(Double(rev))]
        }
        guard canSee(garment, user) else { throw Failure(code: "unauthorized", message: "Unauthorized") }
        if let action = p["action"]?.stringValue {
            if let ifRev = p["if_rev"]?.intValue, ifRev != garment.rev {
                throw Failure(code: "conflict", message: "\(garment.name) changed on Home Assistant",
                              current: try JSONValue.from(view(garment)), kind: "garment", recordID: garment.id)
            }
            guard availableActions(garment).contains(where: { $0.id == action }) else {
                throw Failure(code: "invalid_action", message: "\(action) isn't possible for this garment")
            }
            let updated = try applyTapAction(garment, action: action, station: station)
            var answer: [String: JSONValue] = ["uid": .string(uid), "known": true, "garment": try JSONValue.from(view(updated)),
                                     "available_actions": JSONValue(availableActions(updated).map(\.id)), "applied": .string(action),
                                     "event_type": JSONValue(lastTapEvent?.0), "repeat": .bool(lastTapEvent?.1 ?? false),
                                     "rev": .number(Double(rev))]
            if capabilities.contains(Capability.careUndo) {
                // v0.3.11: `event_id` and `learned` when the tap taught a rule.
                answer["event_id"] = JSONValue(lastLearned?.eventID)
                answer["learned"] = try lastLearned.map { try JSONValue.from($0) } ?? .null
            }
            return .object(answer)
        }
        return ["uid": .string(uid), "known": true, "garment": try JSONValue.from(view(garment)),
                "available_actions": JSONValue(availableActions(garment).map(\.id)), "rev": .number(Double(rev))]
    }

    // MARK: HTTP

    func http(_ request: URLRequest) -> (Int, Data) {
        guard let url = request.url else { return (400, Data()) }
        let path = url.path
        if path.hasSuffix("/auth/token") {
            let form = Self.parseForm(request.httpBody ?? Data())
            switch form["grant_type"] {
            case "authorization_code":
                guard let token = authCodes.removeValue(forKey: form["code"] ?? "") else {
                    return (400, Data(#"{"error":"invalid_request","error_description":"Invalid code"}"#.utf8))
                }
                let refresh = "refresh-\(token)"
                refreshTokens[refresh] = token
                return (200, Data(#"{"access_token":"\#(token)","refresh_token":"\#(refresh)","expires_in":1800,"token_type":"Bearer"}"#.utf8))
            case "refresh_token":
                guard let token = refreshTokens[form["refresh_token"] ?? ""] else {
                    return (400, Data(#"{"error":"invalid_grant"}"#.utf8))
                }
                return (200, Data(#"{"access_token":"\#(token)","expires_in":1800,"token_type":"Bearer"}"#.utf8))
            default:
                return (400, Data(#"{"error":"unsupported_grant_type"}"#.utf8))
            }
        }
        if path.hasSuffix("/manifest.json") { return (200, Data("{}".utf8)) }
        if path.hasSuffix("/api/laundry_hub/photos"), request.httpMethod == "POST" {
            let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
            guard let user = users[token] else { return (401, Data(#"{"message":"Unauthorized"}"#.utf8)) }
            let body = request.httpBody ?? Data()
            guard let id = Self.multipartField("garment_id", in: body), var garment = garments[id] else {
                return (400, Data(#"{"message":"Send garment_id and file"}"#.utf8))
            }
            guard canSee(garment, user) else { return (401, Data(#"{"message":"Unauthorized"}"#.utf8)) }
            idCounter += 1
            let name = "p\(idCounter).jpg"
            photos[name] = body
            photos[thumbName(name)] = body
            garment.photos.append(name)
            let saved = bump(garment)
            garments[id] = saved
            broadcastChanged()
            let data = (try? JSONValue.from(view(saved)).data()) ?? Data()
            return (200, data)
        }
        if path.contains("/api/laundry_hub/photos/") {
            let name = url.lastPathComponent
            if let data = photos[name] { return (200, data) }
            return (404, Data())
        }
        // HA's REST state read (v0.3.9 creates the clean-to-put-away sensor).
        if path.hasSuffix("/api/states/\(CleanSensorReading.entityID)"), request.httpMethod ?? "GET" == "GET" {
            let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
            guard users[token] != nil else { return (401, Data(#"{"message":"Unauthorized"}"#.utf8)) }
            guard capabilities.contains(Capability.cleanToPutAway), let data = try? cleanSensorState.data() else {
                return (404, Data(#"{"message":"Entity not found."}"#.utf8))
            }
            return (200, data)
        }
        return (404, Data())
    }

    static func parseForm(_ data: Data) -> [String: String] {
        var out: [String: String] = [:]
        for pair in String(decoding: data, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            out[parts[0]] = parts[1].removingPercentEncoding ?? parts[1]
        }
        return out
    }

    static func multipartField(_ name: String, in body: Data) -> String? {
        let text = String(decoding: body.prefix(4096), as: UTF8.self)
        guard let range = text.range(of: "name=\"\(name)\"\r\n\r\n") else { return nil }
        return text[range.upperBound...].components(separatedBy: "\r\n").first
    }
}
