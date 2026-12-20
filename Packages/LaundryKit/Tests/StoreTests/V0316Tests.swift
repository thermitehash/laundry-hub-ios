import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.16 (app 1.7): review one purchase card at a time, prefilled from
/// the order email (capability `purchase_prefill`), against FakeHA.
@Suite("Server 0.3.16: per-card purchase review", .serialized)
@MainActor
struct V0316Tests {
    static func demo() async -> FakeHAServer { await DemoData.server() }

    @Test func cardsCarryReviewFieldsThroughTheCache() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["order"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        #expect((try h.permissions).hasPurchasePrefill)
        let sweater = try #require(h.store.purchaseCard("c1"))
        #expect(sweater.orderKey == "northfold:NF-20931")
        let fields = try #require(sweater.reviewFields)
        #expect(fields["name"] == ReviewField(value: "Merino crew sweater", source: "email"))
        #expect(fields["size"]?.value == "M" && fields["size"]?.system == "letter")
        #expect(fields["care"]?.source == "email" && fields["material"]?.value == "100% merino wool")
        #expect(fields["wash_bin"] == ReviewField(value: "bin_darks", source: "suggested", basis: "care"))
        #expect(fields["dry_type"]?.value == "dry_flat")
        #expect(h.store.purchaseCard("c6")?.orderKey == sweater.orderKey, "one order, one key")
        await h.stop()
        // A fresh launch reads the cards back from the cache with the new fields intact.
        let again = try await Harness(token: "demo", server: server, container: h.container)
        #expect(again.store.purchaseCard("c1")?.reviewFields == sweater.reviewFields)
        #expect(again.store.purchaseCard("c1")?.orderKey == sweater.orderKey)
    }

    @Test func olderServersSendNoReviewFields() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["v0315"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        #expect(!(try h.permissions).hasPurchasePrefill)
        let card = try #require(h.store.purchaseCard("c1"))
        #expect(card.reviewFields == nil && card.orderKey == nil)
        #expect(!(try h.permissions).canReviewCard(card), "no per-card review on 0.3.15")
        do {
            _ = try await h.engine.call(.reviewValues("c1"))
            Issue.record("expected unknown_command")
        } catch { #expect(WasherParityTests.code(error) == "unknown_command") }
        await h.stop()
    }

    @Test func reviewValuesSuggestForTheChosenOwner() async throws {
        let server = await Self.demo()
        // Nothing about care or fabric: the suggestion comes from the owner's history with the brand.
        await server.seedCards([PurchaseCard(id: "c9", store: "Northfold", storeKey: "northfold", orderRef: "NF-1",
                                             name: "Zip cardigan", brand: "Northfold", quantity: 1)])
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let card = try #require(h.store.purchaseCard("c9"))
        #expect(card.reviewFields?["wash_bin"] == nil, "no owner on the card: nothing to go on")
        let alex = try await h.engine.call(.reviewValues("c9", owner: .set("person.alex"))).decode(ReviewValues.self)
        #expect(alex.owner == "person.alex")
        #expect(alex.fields["wash_bin"] == ReviewField(value: "bin_darks", source: "suggested", basis: "history"))
        #expect(alex.fields["dry_type"]?.value == "dry_flat", "Alex's Northfold cardigan lies flat")
        let sam = try await h.engine.call(.reviewValues("c9", owner: .set("person.sam"))).decode(ReviewValues.self)
        #expect(sam.fields["wash_bin"] == nil && sam.fields["name"]?.value == "Zip cardigan")
        let nobody = try await h.engine.call(.reviewValues("c9", owner: .set(nil))).decode(ReviewValues.self)
        #expect(nobody.owner == nil)
        await h.stop()
    }

    @Test func newGarmentTakesOwnerSizeAndFields() async throws {
        let server = await Self.demo()
        // The text boxes (0.3.18 sends the pickers' `review` instead; see V0318Tests).
        await server.setCapabilities(DemoData.capabilities0317)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        var state = PurchaseReviewState(card: try #require(h.store.purchaseCard("c1")), isMember: false, me: "person.alex")
        #expect(state.owner == "person.alex")
        state.owner = "person.sam"
        state.apply(try await h.engine.call(.reviewValues("c1", owner: .set("person.sam"))).decode(ReviewValues.self))
        state.set("size", "L Tall")
        state.set("color", "Navy")
        let garment = try await h.engine.call(state.command).decode(Garment.self)
        #expect(garment.owner == "person.sam" && garment.name == "Merino crew sweater")
        #expect(garment.size == GarmentSize(label: "L", system: "letter", cut: "tall"))
        #expect(garment.description?.colors?.first?.name == "Navy")
        #expect(garment.description?.material == ["100% merino wool"] && garment.v3.care == "Hand wash cold, dry flat")
        #expect(garment.washBin == "bin_darks" && garment.dryType == "dry_flat")
        try await h.until("matched") { h.store.purchaseCard("c1")?.status == "matched" }
        #expect(!h.store.purchasesToReview(for: (try h.permissions)).contains { $0.id == "c1" })
        await h.stop()
    }

    @Test func aMultiUnitCardWaitsUntilEveryUnitIsMatched() async throws {
        let server = await Self.demo()
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let joggers = try #require(h.store.purchaseCard("c2"))  // ×2
        #expect(joggers.unmatchedUnits == 2 && joggers.reviewFields?["quantity"]?.value == "2")
        var state = PurchaseReviewState(card: joggers, isMember: false, me: "person.alex")
        state.owner = "person.riley"
        _ = try await h.engine.call(state.command)
        try await h.until("one left") { h.store.purchaseCard("c2")?.unmatchedUnits == 1 }
        let cards = h.store.purchasesToReview(for: (try h.permissions))
        #expect(cards.contains { $0.id == "c2" }, "still in To review")
        let next = try #require(state.nextInOrder(in: cards))
        #expect(next.id == "c2", "Next stays on the same card while units remain")
        let second = state.next(next, me: "person.alex")
        #expect(second.owner == "person.riley", "the owner chosen last is kept")
        _ = try await h.engine.call(second.command)
        try await h.until("matched") { h.store.purchaseCard("c2")?.status == "matched" }
        #expect(second.nextInOrder(in: h.store.purchasesToReview(for: (try h.permissions))) == nil)
        #expect(h.store.purchaseCard("c2")?.matches.count == 2)
        await h.stop()
    }

    @Test func nextGoesToTheOtherItemInTheOrder() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["order"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let state = PurchaseReviewState(card: try #require(h.store.purchaseCard("c1")), isMember: false, me: "person.alex")
        _ = try await h.engine.call(state.command)
        try await h.until("matched") { h.store.purchaseCard("c1")?.status == "matched" }
        let next = try #require(state.nextInOrder(in: h.store.purchasesToReview(for: (try h.permissions))))
        #expect(next.id == "c6" && next.reviewFields?["material"]?.value == "80% wool, 20% nylon")
        #expect(next.reviewFields?["wash_bin"]?.basis == "material")
        await h.stop()
    }

    @Test func membersAddOnlyForThemselves() async throws {
        let server = await Self.demo()
        let riley = try await Harness(token: "member-token", server: server)
        try await riley.start()
        let tank = try #require(riley.store.purchaseCard("c3"))  // assigned to Riley
        #expect((try riley.permissions).canReviewCard(tank))
        // review_values: members always get their own, whatever they send.
        let values = try await riley.engine.call(.reviewValues("c3", owner: .set("person.sam"))).decode(ReviewValues.self)
        #expect(values.owner == "person.riley")
        do {
            _ = try await riley.engine.call(.newGarmentFromReview("c3", owner: .set("person.sam"), size: nil, care: .accept, fields: [:]))
            Issue.record("expected unauthorized")
        } catch { #expect(WasherParityTests.code(error) == "unauthorized") }
        let state = PurchaseReviewState(card: tank, isMember: true, me: "person.riley")
        #expect(state.command.params["owner"] == nil, "members leave owner out")
        let garment = try await riley.engine.call(state.command).decode(Garment.self)
        #expect(garment.owner == "person.riley")
        await riley.stop()
    }
}

extension Harness {
    var permissions: Permissions {
        get throws { Permissions(try #require(store.apiInfo)) }
    }
}
