import Foundation
import LaundryAPI
import Observation
import SwiftData

/// A non-blocking message at the top of the app.
public struct Banner: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// "Changed on Home Assistant — your edit to X wasn't applied" (Re-apply / Dismiss).
        case conflict(command: LaundryCommand, kind: OutboxKind)
        case expiredTaps
        case error
        case info
    }

    public var id = UUID()
    public var kind: Kind
    public var message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }
}

/// The offline-first catalog every screen reads. Server truth lives in
/// SwiftData (`CachedRecord`); pending outbox writes are replayed on top in
/// memory, so dropping or losing one simply reverts to the server's version.
@MainActor
@Observable
public final class LaundryStore {
    public private(set) var state = CatalogState()
    public private(set) var meta = SnapshotMeta()
    public private(set) var rev: Int?
    public private(set) var lastSync: Date?
    public private(set) var apiInfo: APIInfo?
    public private(set) var outboxCount = 0
    /// "<server URL>|<HA user id>" this cache belongs to.
    public private(set) var accountKey: String?
    public private(set) var userName: String?
    /// The server's rev at the last check (`api_info` or `changes`), for Settings → Sync.
    public private(set) var serverRev: Int?
    public var banners: [Banner] = []
    /// The clean-to-put-away garments at the last full `data` read (when
    /// `data.clean_to_put_away` was current).
    var cleanIDsAtFullRead: Set<String>?
    /// The person's garments and steps at the last full read (when `data.flow` was current).
    var flowSignatureAtFullRead: Set<String>?
    /// Live taps from `subscribe` (newest first), for Add and the scan sheet.
    public private(set) var liveTaps: [LiveTap] = []
    /// v0.3.9: `sensor.laundry_hub_clean_to_put_away` as last read (not cached).
    public private(set) var cleanSensor: CleanSensorReading?

    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private var server = CatalogState()
    @ObservationIgnored public var photoURLForOutboxFile: (String) -> URL? = { _ in nil }
    @ObservationIgnored public var onChange: (@MainActor (LaundryStore) -> Void)?

    public init(container: ModelContainer) {
        context = ModelContext(container)
        context.autosaveEnabled = false
        migrateIfNeeded()
        load()
    }

    /// One-time rebuild: caches from before account keying (1.0) may hold
    /// sample data or another account's records. Wipe them; the next connect
    /// does a full `data` load.
    private func migrateIfNeeded() {
        let row = metaRow(create: false)
        guard (row?.format ?? 0) < CacheSchema.format else { return }
        let records = (try? context.fetchCount(FetchDescriptor<CachedRecord>())) ?? 0
        let queued = (try? context.fetchCount(FetchDescriptor<OutboxEntry>())) ?? 0
        if records > 0 || queued > 0 || row != nil {
            Self.log("migration: wiping \(records) cached records and \(queued) queued writes from an older cache")
            try? context.delete(model: CachedRecord.self)
            try? context.delete(model: OutboxEntry.self)
            try? context.delete(model: SyncMetaRecord.self)
            try? context.save()
        }
        metaRow(create: true)?.format = CacheSchema.format
        try? context.save()
    }

    /// Logging hook (the app routes it to Diagnostics).
    nonisolated(unsafe) public static var log: (String) -> Void = { _ in }

    /// Claim the cache for an account. Returns true when the cache belonged to
    /// someone else (or no one) and was wiped, so a full load is needed.
    @discardableResult
    public func claim(accountKey key: String, userName: String?) -> Bool {
        if accountKey == key {
            if let userName, userName != self.userName { self.userName = userName; metaRow(create: true)?.userName = userName; save() }
            return false
        }
        Self.log("cache belongs to \(accountKey == nil ? "no account" : "another account"): wiping")
        wipe()
        accountKey = key
        self.userName = userName
        let row = metaRow(create: true)
        row?.accountKey = key
        row?.userName = userName
        row?.format = CacheSchema.format
        save()
        return true
    }

    public func setServerRev(_ rev: Int?) { serverRev = rev }

    // MARK: Derived

    public var permissions: Permissions {
        apiInfo.map(Permissions.init) ?? Permissions(role: meta.role ?? .admin, owner: nil, capabilities: [],
                                                     wardrobeEnabled: meta.wardrobe.enabled)
    }

    public var hasData: Bool { rev != nil }
    public var wardrobeEnabled: Bool { meta.wardrobe.enabled }
    public var taxonomy: Taxonomy { meta.taxonomy ?? .standard }

    /// Garments visible to this user (members: their owner's only).
    public var garments: [Garment] {
        let permissions = permissions
        return state.garments.values.filter { permissions.canSee($0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var activeGarments: [Garment] { garments.filter(\.isActive) }

    public func garment(_ id: String) -> Garment? { state.garments[id] }
    /// Local ids (`local-…`) that the server answered with a real id.
    public private(set) var remappedIDs: [String: String] = [:]
    /// A garment by id, following an offline-created garment to its real id. Never by tag.
    public func garment(resolving id: String) -> Garment? {
        state.garments[id] ?? remappedIDs[id].flatMap { state.garments[$0] }
    }
    public func garment(uid: String) -> Garment? { state.garments.values.first { $0.uids.contains(uid) } }

    public var washBins: [Zone] {
        state.zones.values.filter { $0.type == ZoneType.washBin }.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    public var dryTypes: [Zone] {
        state.zones.values.filter { $0.type == ZoneType.dryType }.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    /// v0.3.19: the server's closets in order; before 0.3.19 (no `data.closets`) the two defaults.
    public var closets: [Zone] {
        let stored = state.zones.values.filter { $0.type == ZoneType.closet }
            .sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        if !stored.isEmpty { return stored }
        return Station.defaultClosets.enumerated().map { i, id in
            Zone(id: id, type: ZoneType.closet, name: "Closet \(i + 1)", color: [128, 128, 128], order: i)
        }
    }

    /// The closets a garment's page offers: its owner's (Settings → Whose closet).
    /// Every closet when it has no owner, or its owner has no closet.
    public func closetChoices(for garment: Garment) -> [Zone] {
        guard let owner = garment.owner else { return closets }
        let mine = closets.filter { $0.people.contains(owner) }
        return mine.isEmpty ? closets : mine
    }

    public func zone(_ id: String) -> Zone? { state.zones[id] }
    public func zoneName(_ id: String) -> String { state.zones[id]?.name ?? "—" }

    public func personName(_ entityID: String?) -> String {
        guard let entityID else { return "No owner" }
        return meta.persons.first { $0.entityID == entityID }?.name
            ?? entityID.replacingOccurrences(of: "person.", with: "").capitalized
    }

    public var unknownTags: [UnknownTag] {
        state.unknownTags.values.sorted { ($0.lastSeen ?? "") > ($1.lastSeen ?? "") }
    }

    public var waitingCards: [PurchaseCard] {
        state.cards.values.filter(\.isWaiting).sorted { ($0.orderDate ?? $0.created ?? "") > ($1.orderDate ?? $1.created ?? "") }
    }

    public func purchaseCard(_ id: String) -> PurchaseCard? { state.cards[id] }

    /// Cards waiting for this user: every waiting card for admins; for members,
    /// the ones assigned to them (the server sends only those).
    public func purchasesToReview(for permissions: Permissions) -> [PurchaseCard] {
        guard permissions.canSeePurchaseInbox else { return [] }
        let waiting = waitingCards
        return permissions.isAdmin ? waiting : waiting.filter { $0.owner != nil && $0.owner == permissions.owner }
    }

    public var archivedCards: [PurchaseCard] {
        state.cards.values.filter(\.isArchived).sorted { ($0.statusChanged ?? "") > ($1.statusChanged ?? "") }
    }

    public var query: ClosetQuery {
        let zones = state.zones
        let persons = meta.persons
        return ClosetQuery(
            garments: garments,
            zoneName: { zones[$0]?.name ?? "" },
            personName: { id in persons.first { $0.entityID == id }?.name ?? id ?? "" }
        )
    }

    /// Active garments without an owner. Counted here, not from `data.unowned_garments`: `changes` doesn't
    /// carry that number, and an admin's phone has every garment, so this drops with each one that gets an owner.
    public var unownedCount: Int { garments.filter { $0.owner == nil && $0.isActive }.count }

    public func workLabel(for owner: String?) -> String {
        owner.flatMap { meta.owners[$0]?.workLabel } ?? "Work"
    }

    // MARK: Loading

    private func load() {
        let records = (try? context.fetch(FetchDescriptor<CachedRecord>())) ?? []
        var loaded = CatalogState()
        for record in records {
            switch RecordKind(rawValue: record.kind) {
            case .garment: if let g = try? JSONDecoder.laundry.decode(Garment.self, from: record.json) { loaded.garments[g.id] = g }
            case .zone: if let z = try? JSONDecoder.laundry.decode(Zone.self, from: record.json) { loaded.zones[z.id] = z }
            case .unknownTag: if let t = try? JSONDecoder.laundry.decode(UnknownTag.self, from: record.json) { loaded.unknownTags[t.uid] = t }
            case .purchaseCard: if let c = try? JSONDecoder.laundry.decode(PurchaseCard.self, from: record.json) { loaded.cards[c.id] = c }
            case nil: break
            }
        }
        server = loaded
        if let row = metaRow(create: false) {
            rev = row.rev
            lastSync = row.lastSync
            meta = row.meta.flatMap { try? JSONDecoder.laundry.decode(SnapshotMeta.self, from: $0) } ?? SnapshotMeta()
            apiInfo = row.apiInfo.flatMap { try? JSONDecoder.laundry.decode(APIInfo.self, from: $0) }
            accountKey = row.accountKey
            userName = row.userName
        }
        recompute()
    }

    private func metaRow(create: Bool) -> SyncMetaRecord? {
        if let row = try? context.fetch(FetchDescriptor<SyncMetaRecord>()).first { return row }
        guard create else { return nil }
        let row = SyncMetaRecord()
        context.insert(row)
        return row
    }

    // MARK: Server truth

    public func setAPIInfo(_ info: APIInfo) {
        apiInfo = info
        serverRev = info.rev ?? serverRev
        metaRow(create: true)?.apiInfo = try? JSONEncoder.laundry.encode(info)
        save()
        recompute()
    }

    /// Replace everything with a full `data` snapshot.
    public func replaceAll(with snapshot: Snapshot, now: Date = .now) {
        try? context.delete(model: CachedRecord.self)
        server = CatalogState()
        for g in snapshot.garments { write(g) }
        for z in snapshot.washBins + snapshot.dryTypes + snapshot.closets { write(z) }
        for t in snapshot.unknownTags { write(t) }
        var meta = snapshot.meta
        if let purchases = meta.purchases {
            for card in purchases.cards + purchases.archived + purchases.mine + purchases.assigned { write(card) }
            meta.purchases?.cards = []
            meta.purchases?.archived = []
            meta.purchases?.mine = []
            meta.purchases?.assigned = []
        }
        setMeta(meta, rev: snapshot.rev, now: now)
        serverRev = snapshot.rev
        save()
        recompute()
        cleanIDsAtFullRead = Set(cleanToPutAway.map(\.id))
        let me = meta.me
        flowSignatureAtFullRead = me.map { me in Self.flowSignature(garments.filter { $0.owner == me }) }
    }

    /// Apply a `changes` answer (records and tombstones).
    public func apply(_ changes: Changes, now: Date = .now) {
        for g in changes.garments { write(g) }
        for z in changes.zones { write(z) }
        for t in changes.unknownTags { write(t) }
        for c in changes.purchaseCards { write(c) }
        for stone in changes.tombstones { delete(stone.kind, stone.id) }
        if let partial = changes.meta { meta.merge(partial) }
        // The server's rev is the truth: never keep a larger local one.
        setMeta(meta, rev: changes.rev, now: now)
        serverRev = changes.rev
        save()
        recompute()
    }

    /// A single record the server returned for a write.
    public func upsert(_ garment: Garment) {
        write(garment)
        save()
        recompute()
    }

    public func upsert(_ card: PurchaseCard) {
        write(card)
        save()
        recompute()
    }

    /// v0.3.8 `zone/settings` answers with the zone (its settings and summary).
    public func upsert(_ zone: Zone) {
        var z = zone
        if z.rev == nil { z.rev = server.zones[z.id]?.rev }
        write(z)
        save()
        recompute()
    }

    /// A tag that just got attached is no longer unknown.
    /// An attach session ended (cancelled or the tag arrived): drop the `data.link`
    /// copy so it doesn't come back as "Waiting for the tag…" until the next full load.
    public func clearAttachWait(for garmentID: String? = nil) {
        guard let link = meta.link, garmentID == nil || link.garmentID == garmentID else { return }
        meta.link = nil
    }

    // MARK: v0.3 per-person feeds (suggestions, stats, try-ons, settings, drafts)

    /// Stores a feed answered by a direct call (`suggest/get`, `stats/get`, …) so it's
    /// there offline and after a relaunch. `changes` doesn't carry these.
    public func updateFeeds(_ change: (inout SnapshotMeta) -> Void) {
        var copy = meta
        change(&copy)
        guard copy != meta else { return }
        meta = copy
        metaRow(create: true)?.meta = try? JSONEncoder.laundry.encode(copy)
        save()
        onChange?(self)  // notifications follow settings and suggestions
    }

    public func setSuggestion(_ suggestion: Suggestion, for owner: String) {
        updateFeeds { $0.suggestions[owner] = suggestion }
    }

    /// v0.3.30: how to show weather. °C and km/h for a server that doesn't say, as before.
    public var weatherUnits: WeatherUnits {
        permissions.has(Capability.weatherUnits) ? meta.units ?? .metric : .metric
    }

    public func setWearing(_ wearing: WearingToday?, for owner: String) { updateFeeds { $0.wearing[owner] = wearing } }

    /// v0.3.28: what this person has on, or nil (show suggestions). The server decides; the same
    /// rules run here so the card stays right offline: it ends at midnight, and a garment that
    /// went to a bin, a closet or the pile since the pick is no longer worn.
    public func wearing(_ owner: String, now: Date = .now, calendar: Calendar = .current) -> WearingToday? {
        guard permissions.hasWearingToday, var pick = meta.wearing[owner],
              let since = HADate.parse(pick.setAt), calendar.isDate(since, inSameDayAs: now) else { return nil }
        pick.garmentIDs = pick.garmentIDs.filter { id in
            guard let g = garment(id), g.owner == owner, g.isActive, g.isOut else { return false }
            return !g.recentTaps.contains { $0.event == "pile" && (HADate.parse($0.time) ?? .distantPast) > since }
        }
        return pick.garmentIDs.isEmpty ? nil : pick
    }

    public func setStats(_ stats: WardrobeStats, for owner: String) { updateFeeds { $0.stats[owner] = stats } }
    public func setTryons(_ summary: TryonSummary, for owner: String) { updateFeeds { $0.tryons[owner] = summary } }
    public func setDrafts(_ drafts: [Garment]) { updateFeeds { $0.drafts = drafts } }
    /// v0.3.7 care rules and v0.3.8 washer link / load (from `data`, or a command's answer).
    public func setCareRules(_ rules: [CareRule]) { updateFeeds { $0.careRules = rules } }
    public func setWasher(_ washer: WasherConfig) { updateFeeds { $0.washer = washer } }
    public func setLoad(_ load: Load?) { updateFeeds { $0.load = load } }

    /// "Care to confirm (N)": active garments whose care is still a suggestion.
    public var careToConfirm: [Garment] {
        garments.filter { $0.v3.careToConfirm && $0.isActive }
    }

    /// v0.3.15: the progress flow for the signed-in person's own garments, or nil when it
    /// shouldn't show: the server lacks `flow`, or `data.flow` is null (the user isn't linked
    /// to a person). Everything comes from the server:
    /// - `data.flow` while the person's garments still have the steps they had at that read;
    /// - after that (`changes` doesn't carry `data.flow`), counted from each garment's own
    ///   server `flow` / `to_put_away`, which every `changes` pass refreshes;
    /// - a garment moved offline carries an optimistic step until the server's record arrives.
    public var flowCounts: FlowCounts? {
        guard permissions.hasFlow, let server = meta.flow, let me = meta.me else { return nil }
        let mine = garments.filter { $0.owner == me }
        if Self.flowSignature(mine) == flowSignatureAtFullRead { return server }
        return FlowCounts(garments: mine)
    }

    /// Which step each of the person's garments was in (to tell whether `data.flow` is current).
    static func flowSignature(_ garments: [Garment]) -> Set<String> {
        Set(garments.map { "\($0.id)|\($0.v3.flow ?? "-")|\($0.isToPutAway)|\($0.lifecycle)" })
    }

    /// v0.3.8: clean after a load, not put away yet (put away at the laundry).
    public var cleanToPutAway: [Garment] {
        garments.filter { $0.isActive && $0.state == GarmentState.putAway.rawValue && $0.location == Station.laundry }
    }

    /// The "Clean (to put away)" count, best source first:
    /// 1. 0.3.14 `data.clean_to_put_away` (members get their own total), while
    ///    the clean garments this device sees are the ones it saw at that read;
    ///    `changes` doesn't carry the field, so after that it falls through.
    /// 2. The 0.3.9 sensor (household-wide for admins, `by_person` for a member).
    /// 3. Counted from the garments this device has.
    public var cleanToPutAwayCount: Int {
        if permissions.hasCleanCounts, let counts = meta.cleanCounts,
           Set(cleanToPutAway.map(\.id)) == cleanIDsAtFullRead {
            return counts.total
        }
        guard let sensor = cleanSensor, permissions.hasCleanSensor else { return cleanToPutAway.count }
        if apiInfo?.role == .member { return apiInfo?.owner.flatMap { sensor.byPerson[$0] } ?? 0 }
        return sensor.count
    }

    public func setCleanSensor(_ reading: CleanSensorReading?) {
        guard reading != cleanSensor else { return }
        cleanSensor = reading
    }
    public func setOwnerSettings(_ settings: OwnerSettings, for owner: String) {
        updateFeeds { $0.owners[owner] = settings }
    }

    /// The people whose v0.3 feeds to show: a member's own person, or every person an admin can see.
    public var feedOwners: [String] {
        if let owner = apiInfo?.owner, apiInfo?.role == .member { return [owner] }
        var owners = Set(meta.owners.keys)
        owners.formUnion(garments.compactMap(\.owner))
        let persons = meta.persons.map(\.entityID)
        return owners.sorted { a, b in
            let ia = persons.firstIndex(of: a) ?? Int.max, ib = persons.firstIndex(of: b) ?? Int.max
            return ia != ib ? ia < ib : a < b
        }
    }

    public func ownerSettings(_ owner: String?) -> OwnerSettings {
        owner.flatMap { meta.owners[$0] } ?? OwnerSettings()
    }

    public func forgetUnknownTag(_ uid: String) {
        guard server.unknownTags[uid] != nil else { return }
        delete(.unknownTag, uid)
        save()
        recompute()
    }

    public func removeGarment(_ id: String) {
        delete(.garment, id)
        save()
        recompute()
    }

    private func setMeta(_ meta: SnapshotMeta, rev: Int, now: Date) {
        self.meta = meta
        self.rev = rev
        lastSync = now
        let row = metaRow(create: true)
        row?.rev = rev
        row?.lastSync = now
        row?.meta = try? JSONEncoder.laundry.encode(meta)
    }

    /// A server record older than the one we hold is a late answer to an
    /// earlier read (a `changes` reply can finish decoding after a newer write's
    /// result has been applied): keep ours. Full loads start from empty, and a
    /// real server reset always goes through one, so this never blocks a reset.
    private static func isStale(_ incoming: Int?, _ existing: Int?) -> Bool {
        guard let incoming, let existing else { return false }
        return incoming < existing
    }

    private func write(_ g: Garment) {
        guard !Self.isStale(g.rev, server.garments[g.id]?.rev) else { return }
        // v0.3.4: drafts live in `meta.drafts` until kept; they never appear as garments.
        guard !g.isDraft else {
            if server.garments[g.id] != nil { delete(.garment, g.id) }
            return
        }
        server.garments[g.id] = g
        writeRecord(.garment, g.id, g.rev, g)
    }

    private func write(_ z: Zone) {
        guard !Self.isStale(z.rev, server.zones[z.id]?.rev) else { return }
        server.zones[z.id] = z
        writeRecord(.zone, z.id, z.rev, z)
    }

    private func write(_ t: UnknownTag) {
        guard !Self.isStale(t.rev, server.unknownTags[t.uid]?.rev) else { return }
        server.unknownTags[t.uid] = t
        writeRecord(.unknownTag, t.uid, t.rev, t)
    }

    private func write(_ c: PurchaseCard) {
        guard !Self.isStale(c.rev, server.cards[c.id]?.rev) else { return }
        server.cards[c.id] = c
        writeRecord(.purchaseCard, c.id, c.rev, c)
    }

    private func writeRecord<T: Encodable>(_ kind: RecordKind, _ id: String, _ rev: Int?, _ value: T) {
        guard let json = try? JSONEncoder.laundry.encode(value) else { return }
        let key = CachedRecord.key(kind, id)
        var descriptor = FetchDescriptor<CachedRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            existing.rev = rev ?? 0
            existing.json = json
        } else {
            context.insert(CachedRecord(kind: kind, recordID: id, rev: rev ?? 0, json: json))
        }
    }

    private func delete(_ kind: RecordKind, _ id: String) {
        switch kind {
        case .garment: server.garments[id] = nil
        case .zone: server.zones[id] = nil
        case .unknownTag: server.unknownTags[id] = nil
        case .purchaseCard: server.cards[id] = nil
        }
        let key = CachedRecord.key(kind, id)
        try? context.delete(model: CachedRecord.self, where: #Predicate { $0.key == key })
    }

    private func save() {
        do { try context.save() } catch { banners.append(Banner(kind: .error, message: "Couldn't save the cache: \(error.localizedDescription)")) }
    }

    // MARK: Outbox

    public var outbox: [OutboxEntry] {
        (try? context.fetch(FetchDescriptor<OutboxEntry>(sortBy: [SortDescriptor(\.seq)]))) ?? []
    }

    /// Current server rev of a record the command targets (the `if_rev` base).
    public func serverRev(for command: LaundryCommand) -> Int? {
        // Answers and outing moves don't depend on the rest of the record (a fit
        // answer from a notification shouldn't fail because a tap moved the rev).
        if LaundryCommand.revFree.contains(command.name) { return nil }
        // Laundry Hub 0.3.16 and older refuse `if_rev` on these (Tried — returning failed with
        // "not a valid option at 'if_rev'").
        if LaundryCommand.revNeedsIfRevAll.contains(command.name), !permissions.has(Capability.ifRevAll) { return nil }
        if command.name == "tap", let uid = command.params["uid"]?.stringValue {
            return server.garments.values.first { $0.uids.contains(uid) }?.rev
        }
        // Purchase commands take the card's rev, even when they name a garment (v0.2.6).
        if command.name.hasPrefix("purchases/"), let card = command.cardID { return server.cards[card]?.rev }
        if let id = command.garmentID { return server.garments[id]?.rev }
        if let card = command.cardID { return server.cards[card]?.rev }
        if let uid = command.params["uid"]?.stringValue, command.name == "unknown/dismiss" {
            return server.unknownTags[uid]?.rev
        }
        return nil
    }

    /// Queue a write and apply it locally right away.
    @discardableResult
    public func enqueue(_ command: LaundryCommand, label: String, kind: OutboxKind = .write,
                        photoFile: String? = nil, now: Date = .now) -> OutboxEntry {
        let seq = (outbox.last?.seq ?? 0) + 1
        var ifRevs: [String: Int] = [:]
        if command.isBulk {
            for id in command.garmentIDs { if let rev = server.garments[id]?.rev { ifRevs[id] = rev } }
        }
        let entry = OutboxEntry(seq: seq, command: command, ifRev: command.isBulk ? nil : serverRev(for: command),
                                ifRevs: ifRevs, kind: kind, label: label,
                                garmentID: command.garmentID ?? command.params["local_id"]?.stringValue,
                                photoFile: photoFile, createdAt: now)
        context.insert(entry)
        save()
        recompute()
        return entry
    }

    public func removeOutbox(_ entry: OutboxEntry) {
        context.delete(entry)
        save()
        recompute()
    }

    public func saveOutbox() { save() }

    /// After a write succeeds the record's rev moves on; later queued writes
    /// that were based on our own previous version follow it (otherwise they
    /// would conflict with ourselves).
    public func rebase(garment id: String, from oldRev: Int?, to newRev: Int?) {
        guard let newRev else { return }
        for entry in outbox where entry.garmentID == id && entry.ifRev == oldRev {
            entry.ifRev = newRev
        }
        for entry in outbox where entry.decodedIfRevs[id] == oldRev && oldRev != nil {
            var revs = entry.decodedIfRevs
            revs[id] = newRev
            entry.ifRevs = try? JSONEncoder().encode(revs)
        }
        save()
    }

    /// A garment created offline got its real id: point queued writes at it.
    public func remap(localID: String, to realID: String) {
        remappedIDs[localID] = realID
        for entry in outbox where entry.garmentID == localID {
            guard var command = entry.decodedCommand else { continue }
            command.params["garment_id"] = .string(realID)
            entry.setCommand(command)
            entry.garmentID = realID
        }
        save()
        recompute()
    }

    // MARK: Live taps & banners

    public func recordLiveTap(_ tap: LiveTap) {
        liveTaps.insert(tap, at: 0)
        if liveTaps.count > 30 { liveTaps.removeLast(liveTaps.count - 30) }
    }

    public func addBanner(_ banner: Banner) {
        banners.removeAll { $0.message == banner.message }
        banners.append(banner)
    }

    public func dismissBanner(_ id: UUID) { banners.removeAll { $0.id == id } }

    // MARK: Recompute (server truth + pending writes)

    public func recompute() {
        var view = server
        let entries = outbox
        for entry in entries {
            guard var command = entry.decodedCommand else { continue }
            if entry.outboxKind == .photo, let file = entry.photoFile {
                command = LaundryCommand("photo/upload_local", ["garment_id": JSONValue(entry.garmentID), "file": .string(file)])
            }
            LocalMutation.apply(command, to: &view, now: entry.createdAt, photoURL: photoURLForOutboxFile)
        }
        state = view
        Station.setClosets(closets.map { ($0.id, $0.name) })
        outboxCount = entries.count
        onChange?(self)
    }

    // MARK: Sign-out

    /// Delete everything on the device (cache, outbox, meta).
    public func wipe() {
        try? context.delete(model: CachedRecord.self)
        try? context.delete(model: OutboxEntry.self)
        try? context.delete(model: SyncMetaRecord.self)
        try? context.save()
        metaRow(create: true)?.format = CacheSchema.format
        try? context.save()
        accountKey = nil
        userName = nil
        serverRev = nil
        server = CatalogState()
        meta = SnapshotMeta()
        rev = nil
        lastSync = nil
        apiInfo = nil
        banners = []
        liveTaps = []
        cleanSensor = nil
        recompute()
    }
}
