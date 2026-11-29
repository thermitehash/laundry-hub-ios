import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.0–v0.3.4 end to end against the fake server: outings and
/// the pile, fit, the second attach session, suggestions and stats, keep/sell,
/// try-ons, smart add and drafts. Each feature is gated on its capability.
@Suite("Server v0.3 features", .serialized)
@MainActor
struct V3Tests {
    static let v03 = ["changes", "if_rev", "phone_tap", "member_enroll", "untagged_garments", "wear_log", "wear_tracking", "fit",
                      "suggestions", "donate_sell", "tryons", "smart_add"]

    static func server() async -> FakeHAServer {
        let server = await Harness.smallServer()
        await server.setCapabilities(v03)
        await server.setIntegrationVersion("0.3.4")
        return server
    }

    @Test func capabilitiesGateEveryFeature() {
        let old = Permissions(role: .admin, owner: nil, capabilities: ["wear_log", "untagged_garments"], wardrobeEnabled: true)
        #expect(!old.hasWearTracking && !old.hasFit && !old.hasSuggestions && !old.hasDonateSell && !old.hasTryons && !old.hasSmartAdd)
        let new = Permissions(role: .admin, owner: nil, capabilities: Self.v03, wardrobeEnabled: true)
        #expect(new.hasWearTracking && new.hasFit && new.hasSuggestions && new.hasDonateSell && new.hasTryons && new.hasSmartAdd)
        // The wardrobe capabilities also need the wardrobe on.
        let noWardrobe = Permissions(role: .admin, owner: nil, capabilities: Self.v03, wardrobeEnabled: false)
        #expect(noWardrobe.hasFit && !noWardrobe.hasSuggestions && !noWardrobe.hasSmartAdd)
        #expect(Capability.minimumVersion(Capability.wearTracking) == "0.3.0")
        #expect(Capability.minimumVersion(Capability.suggestions) == "0.3.1")
        #expect(Capability.minimumVersion(Capability.tryons) == "0.3.2")
        #expect(Capability.minimumVersion(Capability.smartAdd) == "0.3.4")
        #expect(Compatibility.versionAdding(Capability.fit) == "0.3.0")
    }

    @Test func phoneTapOffersWearActionsAndThePileComesBack() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let outcome = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(outcome.actions.map(\.id).contains("wearing") && outcome.actions.map(\.id).contains("out")
                && outcome.actions.map(\.id).contains("wore"))
        h.engine.applyTap(uid: "04A1B2C3D4E5F6", action: TapAction(id: "wearing"))
        try await h.until("wearing") { h.store.garment("g1")?.isOut == true && h.store.outboxCount == 0 }
        let out = try #require(h.store.garment("g1"))
        #expect(out.outLabel == "Wearing" && out.v3.out?.since != nil)
        // Back to closet from the out row (or the pile reminder's button).
        h.engine.perform(.pileAction("g1", "closet"), label: "back to closet")
        #expect(h.store.garment("g1")?.isOut == false, "applied locally at once")
        try await h.until("put away") { h.store.outboxCount == 0 && h.store.garment("g1")?.garmentState == .putAway }
        // `out`: on the pile, and the wear is logged when it came straight from the closet.
        h.engine.applyTap(uid: "04A1B2C3D4E5F6", action: TapAction(id: "out"))
        try await h.until("on the pile") { h.store.garment("g1")?.v3.out?.pile == true && h.store.outboxCount == 0 }
        #expect(h.store.garment("g1")?.outLabel == "Out")
        #expect((h.store.garment("g1")?.wearCount ?? 0) >= 1)
        await h.stop()
    }

    @Test func fitAnswerNeedsNoRevAndClearsTheQuestion() async throws {
        let server = await Self.server()
        await server.externalEdit("g1") { g in
            g.v3.fitQuestion = FitQuestion(askedAt: HADate.string(.now), kind: "tightness", stage: "tightness",
                                           text: "How's the fit on the Navy cardigan lately?")
        }
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.garment("g1")?.v3.fitQuestion?.text == "How's the fit on the Navy cardigan lately?")
        // A tap moves the rev on; the answer still goes through (no if_rev).
        await server.stationTap(uid: "04A1B2C3D4E5F6", station: "laundry")
        h.engine.perform(.fitAnswer("g1", tightness: -1), label: "fit")
        #expect(h.store.garment("g1")?.v3.fitQuestion == nil)
        try await h.until("answered") { h.store.outboxCount == 0 }
        let sent = try #require(await server.commandLog.last { $0.name == "fit/answer" })
        #expect(sent.params["if_rev"] == nil && sent.params["tightness"]?.intValue == -1)
        // The follow-up details card arrives from the server.
        try await h.until("details") { h.store.garment("g1")?.v3.fitQuestion?.isDetails == true }
        #expect(h.store.banners.allSatisfy { if case .conflict = $0.kind { false } else { true } })
        await h.stop()
    }

    @Test func secondAttachSessionShowsTheServersRefusal() async throws {
        let server = await Self.server()
        await server.simulateLinkSession(garmentID: "g2", by: "Sam", token: "sam-token")
        let h = try await Harness(server: server)
        try await h.start()
        // The full read carries someone else's session with its starter.
        #expect(h.store.meta.link?.by == "Sam")
        do {
            _ = try await h.engine.call(.attachTag("g1"))
            Issue.record("a second session should be refused")
        } catch let error as HAError {
            #expect(error.code == "link_busy")
            #expect(error.localizedDescription.hasPrefix("Sam is linking a tag — try again in"))
        }
        #expect(Compatibility.isKnownErrorCode("link_busy"))
        await h.stop()
    }

    @Test func memberSeesSomeoneElsesSessionWithoutTheGarment() throws {
        let json = #"{"garment_id": null, "replace": false, "expires": "2026-11-30T08:00:00+00:00", "by": "Alex"}"#
        let link = try JSONDecoder().decode(TagLinkWait.self, from: Data(json.utf8))
        #expect(link.garmentID == nil && link.by == "Alex")
    }

    @Test func suggestionsStatsAndFeedsAfterSync() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let answer = try await h.engine.call(.suggest(owner: "person.alex"))
        let suggestion = try answer.decode(Suggestion.self)
        #expect(!suggestion.outfits.isEmpty)
        #expect(h.store.meta.suggestions["person.alex"]?.outfits.count == suggestion.outfits.count, "kept for Home and offline")
        let wildcard = suggestion.outfits.first(where: \.wildcard)
        #expect(wildcard != nil)
        // Wear this / Skip goes through the outbox and updates the stored outfit.
        let first = try #require(suggestion.outfits.first)
        h.engine.perform(.suggestRespond(owner: "person.alex", outfit: first.id, response: "skip"), label: "skip")
        try await h.until("skipped") {
            h.store.outboxCount == 0 && h.store.meta.suggestions["person.alex"]?.outfits.first?.response == "skip"
        }
        await h.engine.refreshFeeds(force: true)
        #expect(h.store.meta.stats["person.alex"] != nil)
        #expect(h.store.meta.owners["person.alex"] != nil, "owner settings read")
        await h.stop()
    }

    @Test func sellWritesAListingAndArchivedFilterFindsIt() async throws {
        let server = await Self.server()
        await server.externalEdit("g1") { g in
            g.purchase = PurchaseInfo(store: "Northfold", price: 89, currency: "USD")
            g.v3.stillWant = StillWant(skips: 8, eligibleDays: 130)
        }
        let h = try await Harness(server: server)
        try await h.start()
        h.engine.perform(.stillWant("g1", "sell"), label: "sell")
        #expect(h.store.garment("g1")?.lifecycle == "for_sale" && h.store.garment("g1")?.v3.stillWant == nil)
        try await h.until("listing") { h.store.outboxCount == 0 && h.store.garment("g1")?.v3.listing != nil }
        let listing = try #require(h.store.garment("g1")?.v3.listing)
        #expect(listing.price == 31 && !listing.title.isEmpty)
        #expect(h.store.query.filtered(ClosetFilters()).allSatisfy { $0.id != "g1" }, "not in the active closet")
        #expect(h.store.query.filtered(.archivedOnly).map(\.id) == ["g1"])
        // Donate frees the tags.
        h.engine.perform(.lifecycle("g1", .donated), label: "donate")
        try await h.until("donated") { h.store.outboxCount == 0 && h.store.garment("g1")?.lifecycle == "donated" }
        #expect(h.store.garment("g1")?.uids.isEmpty == true)
        await h.stop()
    }

    @Test func triedReturningArchivesTheCardAndFillsTheList() async throws {
        let server = await Self.server()
        var meta = await server.meta
        meta.purchases = PurchasesInfo(connected: true)
        await server.setMeta(meta)
        await server.seedCards([PurchaseCard(id: "c1", store: "Old Navy", storeKey: "old_navy", orderDate: "2026-11-20", currency: "USD",
                                             name: "Wow Jeans", brand: "Old Navy", size: "M", unitPrice: 34.99, owner: "person.alex")])
        let h = try await Harness(server: server)
        try await h.start()
        h.engine.perform(.tryonFromCard("c1"), label: "tried")
        #expect(h.store.purchaseCard("c1")?.isWaiting == false, "off the inbox at once")
        try await h.until("listed") { h.store.outboxCount == 0 && h.store.meta.tryons.values.contains { $0.count == 1 } }
        let summary = try #require(h.store.meta.tryons.values.first { $0.count == 1 })
        #expect(summary.items.first?.name == "Wow Jeans" && summary.waitingRefund == 34.99)
        #expect(summary.notes(forBrand: "old navy").first?.size == "M", "size notes match the brand without case")
        // Refunded moves the money over.
        let item = try #require(summary.items.first)
        h.engine.perform(.tryonUpdate(item.id, outcome: "refunded"), label: "refunded")
        try await h.until("refunded") { h.store.meta.tryons.values.contains { $0.refunded == 34.99 } }
        await h.stop()
    }

    @Test func returnedItFreesTheTags() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        h.engine.perform(.garmentReturned("g1", reasons: ["too_small"]), label: "returned")
        #expect(h.store.garment("g1")?.lifecycle == "returned" && h.store.garment("g1")?.uids.isEmpty == true)
        try await h.until("sent") { h.store.outboxCount == 0 }
        #expect(await h.server.tryonList.first?.reasons == ["too_small"])
        await h.stop()
    }

    @Test func smartAddPreviewEditAndSave() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let json = try await h.engine.call(.importPreview(url: "https://shop.example.com/products/ferrosi-pants?utm_source=x"))
        let preview = try json.decode(SmartPreview.self)
        #expect(preview.methodText == "Read from store data")
        #expect(preview.relatedItems.map(\.kindLabel) == ["Pairs with", "Similar"])
        var edits = SmartEdits(preview)
        edits.name = "Black Ferrosi pants"
        edits.price = "79"
        let changes = edits.changes(from: preview)
        #expect(changes.keys.sorted() == ["name", "price"], "only what changed is sent")
        let saved = try await h.engine.call(.importSave(token: preview.token, edits: changes)).decode(Garment.self)
        #expect(saved.name == "Black Ferrosi pants" && saved.purchase?.price == 79 && !saved.isTagged)
        try await h.until("in the closet") { h.store.garment(saved.id) != nil }
        #expect(h.store.garment(saved.id)?.v3.stylingNotes != nil)
        // A store that blocks reading asks for a screenshot.
        await h.server.setImportBlocked(true)
        await #expect(throws: HAError.self) { try await h.engine.call(.importPreview(url: "https://blocked.example.com/p/1")) }
        await h.stop()
    }

    @Test func draftsNeverAppearUntilKept() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let before = h.store.garments.count
        let photo = Data([0xFF, 0xD8, 0xFF, 0xD9])
        _ = try await h.engine.call(.drafts("create", photos: [photo, photo, photo]))
        #expect(h.store.meta.drafts.count == 3)
        await h.engine.syncChanges()
        try await h.engine.fullRead()
        #expect(h.store.garments.count == before, "drafts stay out of the closet, changes and data")
        #expect(h.store.meta.drafts.count == 3, "but the full read lists them as drafts")
        let keep = try #require(h.store.meta.drafts.first)
        _ = try await h.engine.call(.drafts("keep", garmentIDs: [keep.id]))
        try await h.until("kept") { h.store.garment(keep.id) != nil }
        let discard = try #require(h.store.meta.drafts.first)
        _ = try await h.engine.call(.drafts("discard", garmentIDs: [discard.id]))
        #expect(h.store.meta.drafts.count == 1)
        #expect(h.store.garment(discard.id) == nil)
        await h.stop()
    }

    @Test func refreshFromLinkFillsOnlyEmptyFields() async throws {
        let server = await Self.server()
        await server.externalEdit("g1") { g in g.purchase = PurchaseInfo(store: "Northfold", productURL: "https://northfold.example/p/1") }
        let h = try await Harness(server: server)
        try await h.start()
        let result = try await h.engine.call(.refreshFromLink("g1"))
        let filled = result["filled"]?.arrayValue ?? []
        #expect(!filled.isEmpty)
        #expect(h.store.garment("g1")?.v3.care != nil)
        await h.stop()
    }

    @Test func olderServerHasNoneOfIt() async throws {
        let server = await Harness.smallServer()
        await server.setCapabilities(["changes", "if_rev", "phone_tap", "wear_log"])
        let h = try await Harness(server: server)
        try await h.start()
        let outcome = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(!outcome.actions.contains { $0.isWearAction })
        await #expect(throws: HAError.self) { try await h.engine.call(.suggest(owner: nil)) }
        await h.stop()
    }

    @Test func draftEditAndKeepWithEditsInOneCall() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let photo = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let created = try await h.engine.call(.drafts("create", photos: [photo, photo]))
        #expect(created["done"]?.arrayValue?.count == 2 && created["count"]?.intValue == 2)
        let first = try #require(h.store.meta.drafts.first)
        #expect(first.v3.draft?.readBy == "ai", "oldest first, with what was read")
        _ = try await h.engine.call(.drafts("edit", garmentIDs: [first.id], edits: ["name": "Grey merino crew"]))
        #expect(h.store.meta.drafts.first?.name == "Grey merino crew" && h.store.garment(first.id) == nil, "still a draft")
        _ = try await h.engine.call(.drafts("keep", garmentIDs: [first.id], edits: ["brand": "Uniqlo", "size": "M"]))
        try await h.until("kept with edits") { h.store.garment(first.id)?.brand == "Uniqlo" }
        #expect(h.store.garment(first.id)?.size?.label == "M" && h.store.garment(first.id)?.v3.draft == nil)
        await h.stop()
    }

    @Test func membersCantChangeADraftsOwner() async throws {
        let h = try await Harness(token: "member-token", server: await Self.server())
        try await h.start()
        _ = try await h.engine.call(.drafts("create", photos: [Data([1])]))
        let draft = try #require(h.store.meta.drafts.first)
        await #expect(throws: HAError.self) {
            try await h.engine.call(.drafts("edit", garmentIDs: [draft.id], edits: ["owner": "person.sam"]))
        }
        await h.stop()
    }

    @Test func unassignedCardHasNoTriedReturning() {
        let admin = Permissions(role: .admin, owner: nil, capabilities: ["tryons"], wardrobeEnabled: true)
        #expect(!admin.canTryOnReturn(PurchaseCard(id: "c1", name: "Tee")))
        #expect(admin.canTryOnReturn(PurchaseCard(id: "c1", name: "Tee", owner: "person.alex")))
    }
}
