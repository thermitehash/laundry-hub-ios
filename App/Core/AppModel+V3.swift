import Foundation
import HAClient
import LaundryAPI
import Store
import UIKit

/// v0.3 actions behind the new cards and screens. Writes that change one garment
/// go through the outbox (offline-safe, applied locally first); reads, AI calls
/// and previews need a connection and say so when there isn't one.
extension AppModel {
    // MARK: Feature notes

    /// "Needs Laundry Hub 0.3.1", or "Turn on the wardrobe…" when the server is new
    /// enough but the capability needs the wardrobe.
    func needsNote(_ capability: String) -> String {
        let version = Capability.minimumVersion(capability) ?? "0.3"
        let wardrobeOnly = [Capability.suggestions, Capability.donateSell, Capability.tryons, Capability.smartAdd,
                            Capability.wearingToday]
        if wardrobeOnly.contains(capability), let current = store.apiInfo?.integrationVersion,
           Compatibility.version(current, atLeast: version), !store.wardrobeEnabled {
            return "Needs the wardrobe turned on in Laundry Hub"
        }
        return "Needs Laundry Hub \(version)"
    }

    // MARK: Outings (v0.3.0)

    func pileAction(_ garment: Garment, _ action: String) {
        perform(.pileAction(garment.id, action), label: action == "closet" ? "putting \(garment.name) back" : "\(garment.name) to laundry")
        showToast(action == "closet" ? "Back in the closet" : "In the laundry")
    }

    // MARK: Fit (v0.3.0)

    func fitAnswer(_ garment: Garment, tightness: Int? = nil, length: Int? = nil, look: Int? = nil, stillFits: Bool? = nil) {
        perform(.fitAnswer(garment.id, tightness: tightness, length: length, look: look, stillFits: stillFits),
                label: "your fit answer for \(garment.name)")
        showToast("Thanks")
    }

    func fitSkip(_ garment: Garment) { perform(.fitSkip(garment.id), label: "skipping the fit question") }

    func fitPause(owner: String?) {
        perform(.fitPause(owner: owner), label: "pausing fit questions")
        if let owner {
            var settings = store.ownerSettings(owner)
            settings.fitPausedUntil = HADate.string(Date().addingTimeInterval(30 * 86_400))
            store.setOwnerSettings(settings, for: owner)
        }
        showToast("Fit questions paused for 30 days")
    }

    func retireDismiss(_ garment: Garment) { perform(.fitRetireDismiss(garment.id), label: "keeping \(garment.name)") }

    /// `owner/settings` (members: their own person only).
    func updateOwnerSettings(_ owner: String, _ changes: [String: JSONValue]) async {
        if let result = await call(.ownerSettings(owner: owner, changes)),
           let settings = try? result.decode(OwnerSettings.self) {
            store.setOwnerSettings(settings, for: owner)
        }
    }

    /// Settings → Days & suggestions (1.16). Returns what went wrong, for the page to show.
    func saveSchedule(_ owner: String, _ changes: [String: JSONValue]) async -> String? {
        switch await smartCall(.ownerSettings(owner: owner, ["schedule": .object(changes)])) {
        case .failure(let error): return error.message
        case .success:
            // Turning the daily suggestion on is the moment to ask for permission.
            let turnsOn = changes["deliver"]?.stringValue.map { $0 != "off" } == true
            if settings.notificationMode != .off { notifications.replan(requestPermission: turnsOn) }
            showToast("Saved")
            return nil
        }
    }

    // MARK: Suggestions (v0.3.1)

    /// Today's outfit: "Suggest again", Occasion, Athletic. Computes on the server.
    @discardableResult
    func suggest(owner: String?, context: String = "auto") async -> Suggestion? {
        guard let result = await call(.suggest(owner: owner, context: context), timeout: .seconds(90)) else { return nil }
        return try? result.decode(Suggestion.self)
    }

    func respond(owner: String?, outfit: Outfit, response: String) {
        perform(.suggestRespond(owner: owner, outfit: outfit.id, response: response), label: "your answer to today's outfit")
        if let owner, var suggestion = store.meta.suggestions[owner],
           let index = suggestion.outfits.firstIndex(where: { $0.id == outfit.id }) {
            suggestion.outfits[index].response = response
            store.setSuggestion(suggestion, for: owner)
        }
        if response == "wear", let owner { store.setWearing(nil, for: owner) }  // the newest choice shows
        showToast(response == "skip" ? "Skipped" : "Enjoy!")
    }

    // MARK: Wearing today (v0.3.28)

    /// "Pick what Sam is wearing", as the panel says it.
    func firstName(_ owner: String) -> String {
        let name = store.personName(owner)
        return name.split(separator: " ").first.map(String.init) ?? name
    }

    /// What `owner` has on, until midnight; an empty list goes back to suggestions. Sent
    /// directly, never queued: sent a day late it would become the wrong day's pick.
    /// Returns what went wrong, for the sheet to show.
    func setWearing(owner: String, garments: [String]) async -> String? {
        switch await smartCall(.setWearing(owner: owner, garments)) {
        case .failure(let error): return error.message
        case .success:
            await engine?.syncChanges()  // the garments that went out
            showToast(garments.isEmpty ? "Back to suggestions" : "The outfit card shows what's on")
            return nil
        }
    }

    // MARK: Keep, store, donate, sell (v0.3.1)

    func stillWant(_ garment: Garment, _ choice: String) {
        perform(.stillWant(garment.id, choice), label: "your answer for \(garment.name)")
        showToast(["keep": "Kept", "store": "Stored", "donate": "Marked for donation", "sell": "Listing written"][choice] ?? "Saved")
    }

    func setLifecycle(_ garment: Garment, _ value: Lifecycle) {
        perform(.lifecycle(garment.id, value), label: "the status of \(garment.name)")
        showToast("Saved")
    }

    func rewriteListing(_ garment: Garment) async {
        if await call(.listing(garment.id)) != nil {
            await engine?.syncChanges()
            showToast("Listing written")
        }
    }

    /// Title, text and price, ready to paste into a marketplace.
    func copyListing(_ listing: Listing) {
        var text = "\(listing.title)\n\n\(listing.text)"
        if let price = Format.money(listing.price, listing.currency ?? store.meta.wardrobe.currency) { text += "\n\n\(price)" }
        UIPasteboard.general.string = text
        showToast("Copied")
    }

    // MARK: Try-ons and returns (v0.3.2)

    /// `owner`: 0.3.9's "Whose was this?" for an unassigned card.
    func triedReturning(_ card: PurchaseCard, owner: String? = nil) {
        perform(.tryonFromCard(card.id, owner: owner), label: "adding \(card.name) to Tried & returned")
        showToast("Added to Tried & returned", seconds: 6, action: (label: "Add a reason", run: { [weak self] in self?.router.openTryons() }))
    }

    /// An admin trying on an unassigned card picks whose it was (0.3.9). A member
    /// can only pick themselves, so the server assigns it to them without asking.
    func needsWhoseWasThis(_ card: PurchaseCard) -> Bool {
        card.owner == nil && permissions.hasTryonAssign && permissions.isAdmin
    }

    /// Household people; the acting person (`data.me`) first.
    var whoseWasThisChoices: [Person] {
        let me = store.meta.me
        return store.meta.persons.sorted { a, b in (a.entityID == me ? 0 : 1) < (b.entityID == me ? 0 : 1) }
    }

    func returned(_ garment: Garment, reasons: [String], note: String?) {
        perform(.garmentReturned(garment.id, reasons: reasons, note: note), label: "returning \(garment.name)")
        showToast("Added to Tried & returned")
    }

    func updateTryon(_ item: TryOn, outcome: String? = nil, reasons: [String]? = nil) {
        perform(.tryonUpdate(item.id, outcome: outcome, reasons: reasons), label: "updating \(item.name ?? "a return")")
        // Show it at once; the server's list replaces this.
        for (owner, var summary) in store.meta.tryons {
            guard let index = summary.items.firstIndex(where: { $0.id == item.id }) else { continue }
            if let outcome { summary.items[index].outcome = outcome }
            if let reasons { summary.items[index].reasons = reasons }
            store.setTryons(summary, for: owner)
        }
    }

    func deleteTryon(_ item: TryOn) {
        perform(.tryonDelete(item.id), label: "removing \(item.name ?? "a return")")
        for (owner, var summary) in store.meta.tryons {
            summary.items.removeAll { $0.id == item.id }
            summary.triedInStore.removeAll { $0.id == item.id }
            summary.count = summary.items.count
            store.setTryons(summary, for: owner)
        }
    }

    func refreshTryons() async { await engine?.refreshFeeds(force: true) }

    // MARK: Smart add (v0.3.4)

    /// Errors as the person should read them; `import_needs_screenshot` is returned, not shown.
    func smartCall(_ command: LaundryCommand) async -> Result<JSONValue, SmartAddError> {
        guard let engine else { return .failure(.other("Not signed in.")) }
        do {
            return .success(try await engine.call(command, timeout: .seconds(120)))
        } catch let error as HAError where error.code == "import_needs_screenshot" {
            return .failure(.needsScreenshot(error.localizedDescription))
        } catch let error as HAError where error == .notConnected {
            return .failure(.other("This needs a connection to Home Assistant. Try again when you're online."))
        } catch {
            return .failure(.other(error.localizedDescription))
        }
    }

    func refreshFromLink(_ garment: Garment) async -> String? {
        guard let result = await call(.refreshFromLink(garment.id), timeout: .seconds(90)) else { return nil }
        let filled = result["filled"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let text = filled.isEmpty ? "Nothing new on the store page"
            : "Filled in " + filled.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
        showToast(text)
        return text
    }

    /// Keep (optionally with edits, in one call) or discard a draft (v0.3.5).
    func draftAction(_ draft: Garment, keep: Bool, edits: [String: JSONValue] = [:]) async {
        guard await call(.drafts(keep ? "keep" : "discard", garmentIDs: [draft.id], edits: keep ? edits : [:])) != nil else {
            await engine?.refreshDrafts()  // put it back in the queue
            return
        }
        if keep { await engine?.syncChanges() }
        showToast(keep ? "Added \(edits["name"]?.stringValue ?? draft.name)" : "Discarded")
    }

    /// Links shared to "Add to Laundry Hub" while it couldn't finish (offline, signed out).
    func takeSharedLinks() -> [String] {
        let defaults = SharedConfig.defaults
        let links = defaults.stringArray(forKey: SharedConfig.sharedLinksKey) ?? []
        if !links.isEmpty { defaults.removeObject(forKey: SharedConfig.sharedLinksKey) }
        return links
    }
}

enum SmartAddError: Error, Equatable {
    case needsScreenshot(String)
    case other(String)

    var message: String {
        switch self {
        case .needsScreenshot(let text), .other(let text): text
        }
    }
}
