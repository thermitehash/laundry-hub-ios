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
        guard info.capabilities.contains(Capability.suggestions) || info.capabilities.contains(Capability.tryons) else {
            return false
        }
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
        [Capability.suggestions, Capability.tryons, Capability.smartAdd, Capability.fit, Capability.wearTracking]
            .contains(where: info.capabilities.contains)
    }

    /// Reads every feed this server and user have. `force` skips the 15 s throttle.
    public func refreshFeeds(force: Bool = false) async {
        guard isConnected, compatibility.isCompatible else { return }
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
        case "suggest/respond":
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
        case "tryon/from_card", "garment/returned", "tryon/update", "tryon/delete", "tryon/add":
            // The list and totals change: read them again.
            Task { await self.refreshFeeds(force: true) }
        default:
            break
        }
    }
}
