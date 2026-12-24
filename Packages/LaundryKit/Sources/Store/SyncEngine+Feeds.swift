import Foundation
import HAClient
import LaundryAPI

/// v0.3.1+ per-person feeds: suggestions, stats, Tried & returned, settings and
/// bulk-add drafts. `changes` doesn't carry them, so after a sync the engine asks
/// for each (cheap reads), and a connect re-reads the snapshot every few hours.
/// Nothing here ever computes a suggestion: that only happens when the person asks
/// (`suggest/get` with `refresh`), or on the server's own morning schedule.
extension SyncEngine {
    /// A full read on this connect, so the latest suggestion and stats come along.
    func needsFeedsReload(_ info: APIInfo) -> Bool {
        let feeds = [Capability.suggestions, Capability.tryons, Capability.loads]
        guard feeds.contains(where: info.capabilities.contains) else {
            return false
        }
        // A load was running when the app last saw it: where is it now?
        if info.capabilities.contains(Capability.loads), store.meta.load?.isRunning == true { return true }
        // Updated to 0.3.30 while the app was open: the units only come with `data`.
        if info.capabilities.contains(Capability.weatherUnits), store.meta.units == nil { return true }
        guard let last = lastFullReadAt else { return true }
        return Date().timeIntervalSince(last) > Self.feedsFullReadInterval
    }

    /// Debounced: many `changed` events in a row cause one refresh.
    func scheduleFeedsRefresh(delay: Duration = .milliseconds(1200)) {
        guard store.apiInfo.map(Self.hasFeeds) == true else { return }
        feedsTask?.cancel()
        feedsTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.refreshFeeds()
        }
    }

    static func hasFeeds(_ info: APIInfo) -> Bool {
        [Capability.suggestions, Capability.tryons, Capability.smartAdd, Capability.fit, Capability.wearTracking,
         Capability.careSuggest]
            .contains(where: info.capabilities.contains)
    }

    /// Reads every feed this server and user have. `force` skips the 15 s throttle.
    public func refreshFeeds(force: Bool = false) async {
        guard isConnected, compatibility.isCompatible else { return }
        await refreshWearing()  // one small read, never throttled: a pick made elsewhere shows right away
        if !force, let last = lastFeedsAt, Date().timeIntervalSince(last) < 15 { return }
        lastFeedsAt = Date()
        let p = store.permissions
        for owner in store.feedOwners.prefix(8) {
            if p.hasSuggestions {
                if let stats = try? await call(.stats(owner: owner)).decode(WardrobeStats.self) {
                    store.setStats(stats, for: owner)
                }
                // Only the latest one: refresh false never needs the AI when one exists.
                if store.meta.suggestions[owner] != nil,
                   let suggestion = try? await call(.suggest(owner: owner, refresh: false)).decode(Suggestion.self) {
                    store.setSuggestion(suggestion, for: owner)
                }
            }
            if p.hasTryons, let summary = try? await call(.tryonList(owner: owner)).decode(TryonSummary.self) {
                store.setTryons(summary, for: owner)
            }
            if p.hasFit || p.hasWearTracking,
               let settings = try? await call(.ownerSettings(owner: owner)).decode(OwnerSettings.self) {
                store.setOwnerSettings(settings, for: owner)
            }
        }
        if p.canSmartAdd { await refreshDrafts() }
        if p.hasCareSuggest, let result = try? await call(.careRules) {
            applyFeedResult(result, of: .careRules)
        }
    }

    /// v0.3.28: `changes` doesn't carry the picks, so they're read from the outfit card's data
    /// (up to six people a call). A pick made here while the read was running wins.
    func refreshWearing() async {
        guard store.permissions.hasWearingToday else { return }
        let owners = store.feedOwners
        for start in stride(from: 0, to: owners.count, by: 6) {
            let people = Array(owners[start..<min(start + 6, owners.count)])
            let before = store.meta.wearing
            guard let result = try? await call(.outfitCard(people: people)), store.meta.wearing == before else { continue }
            var wearing = before
            for person in result["people"]?.arrayValue ?? [] where person["allowed"]?.boolValue == true {
                guard let owner = person["owner"]?.stringValue else { continue }
                wearing[owner] = try? person["wearing"]?.decode(WearingToday.self)
            }
            store.updateFeeds { $0.wearing = wearing }
        }
    }

    /// v0.3.8: `changes` doesn't carry the load or the washer, and there's no
    /// read for them but `data`. While a load runs (or just after a load
    /// command), a `changed` event re-reads the snapshot, at most every 20 s.
    func scheduleLoadRefresh(force: Bool = false) {
        guard store.permissions.hasLoads else { return }
        guard force || store.meta.load?.isRunning == true else { return }
        if !force, let last = lastFullReadAt, Date().timeIntervalSince(last) < 20 { return }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            try? await self?.fullRead()
        }
    }

    /// v0.3.9: the "Clean (to put away)" count comes from the server's sensor
    /// (`GET /api/states/…`, which members can read too). Read after a full
    /// load, and when the garments this device sees enter or leave that state.
    func scheduleCleanRefresh(force: Bool = false) {
        guard store.permissions.hasCleanSensor else { return }
        let ids = Set(store.cleanToPutAway.map(\.id))
        guard force || ids != lastCleanIDs || store.cleanSensor == nil else { return }
        lastCleanIDs = ids
        cleanTask?.cancel()
        cleanTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.refreshCleanSensor()
        }
    }

    public func refreshCleanSensor() async {
        guard isConnected, compatibility.isCompatible else { return }
        do {
            let state = try await client.entityState(CleanSensorReading.entityID)
            store.setCleanSensor(CleanSensorReading(state: state))
        } catch {
            // Missing or not readable: count locally.
            diag("sync", "clean sensor: \(error.localizedDescription)")
            store.setCleanSensor(nil)
        }
    }

    public func refreshDrafts() async {
        guard let result = try? await call(.drafts("list")) else { return }
        applyFeedResult(result, of: .drafts("list"))
    }

    /// v0.3 answers that carry a feed: store it where the UI reads it.
    func applyFeedResult(_ result: JSONValue, of command: LaundryCommand) {
        let owner = command.params["owner"]?.stringValue ?? store.feedOwners.first
        switch command.name {
        case "garment/drafts":
            if let list = result["drafts"]?.arrayValue {
                store.setDrafts(list.compactMap { try? $0.decode(Garment.self) })
            }
        case "suggest/get":
            if let suggestion = try? result.decode(Suggestion.self), let who = suggestion.owner ?? owner {
                store.setSuggestion(suggestion, for: who)
            }
        case "wearing/set":
            if let who = result["owner"]?.stringValue ?? owner {
                store.setWearing(try? result["wearing"]?.decode(WearingToday.self), for: who)
            }
        case "suggest/respond":
            // v0.3.28: choosing a suggestion replaces the pick.
            if command.params["response"]?.stringValue == "wear", let owner { store.setWearing(nil, for: owner) }
            if let outfit = try? result["outfit"]?.decode(Outfit.self), let owner,
               var suggestion = store.meta.suggestions[owner],
               let index = suggestion.outfits.firstIndex(where: { $0.id == outfit.id }) {
                suggestion.outfits[index] = outfit
                store.setSuggestion(suggestion, for: owner)
            }
        case "stats/get":
            if let stats = try? result.decode(WardrobeStats.self), let owner { store.setStats(stats, for: owner) }
        case "tryon/list":
            if let summary = try? result.decode(TryonSummary.self), let owner { store.setTryons(summary, for: owner) }
        case "owner/settings", "fit/pause":
            if let settings = try? result.decode(OwnerSettings.self), let who = result["owner"]?.stringValue ?? owner,
               command.name == "owner/settings" {
                store.setOwnerSettings(settings, for: who)
            } else if command.name == "fit/pause", let who = result["owner"]?.stringValue ?? owner {
                var settings = store.ownerSettings(who)
                settings.fitPausedUntil = result["paused_until"]?.stringValue
                store.setOwnerSettings(settings, for: who)
            }
        case "care/rules", "care/rule_delete":
            if let list = result["rules"]?.arrayValue { store.setCareRules(list.compactMap { try? $0.decode(CareRule.self) }) }
        case "care/undo_learned":
            // The rule that tap taught is gone (or back as it was).
            Task { if let rules = try? await self.call(.careRules) { self.applyFeedResult(rules, of: .careRules) } }
        case "care/confirm":
            // A correction teaches a rule: read the list again.
            if result["rule"]?.objectValue != nil {
                Task { if let rules = try? await self.call(.careRules) { self.applyFeedResult(rules, of: .careRules) } }
            }
        case "care/bulk_confirm":
            Task { await self.syncChanges() }
        case "load/start", "load/done", "load/cancel", "load/pause", "load/resume", "load/dry_set":
            if result["load"] != nil { store.setLoad(try? result["load"]?.decode(Load.self)) }
            // Garment states changed (drying, clean): fetch them.
            Task { await self.syncChanges() }
        case "washer/config":
            if let washer = try? result.decode(WasherConfig.self) { store.setWasher(washer) }
        case "garment/assign_unowned":
            // Owners, stats and people's settings change along with the garments: read everything.
            Task { await self.refresh(full: true) }
        case "zone/settings":
            if let zone = try? result.decode(Zone.self) { store.upsert(zone) }
        case "tryon/from_card", "garment/returned", "tryon/update", "tryon/delete", "tryon/add":
            // The list and totals change: read them again.
            Task { await self.refreshFeeds(force: true) }
        default:
            break
        }
    }
}
