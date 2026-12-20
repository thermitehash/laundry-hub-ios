import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.18 (app 1.11): suggestions, structured pickers and care symbols in
/// the purchase review (capabilities `review_suggestions`, `structured_review`,
/// `care_symbols`, `purchase_reread`).
@Suite("Server 0.3.18: structured review", .serialized)
@MainActor
struct V0318Tests {
    static let vest = PurchaseCard(id: "le1", store: "Lands' End", storeKey: "lands_end", orderRef: "8176491-1",
                                   orderDate: "2026-11-24", currency: "USD",
                                   name: "Women's Tall FeatherFree Quilted Insulated Vest", color: "Estate Green",
                                   size: "XL", unitPrice: 69.95,
                                   reviewFields: ReviewFields(["care": ReviewField(value: "Machine wash cold, gentle cycle. Tumble dry low.",
                                                                                   source: "email")]))

    static func server(_ capabilities: [String]) async -> FakeHAServer {
        let server = await Harness.smallServer()
        var meta = await server.meta
        meta.purchases = PurchasesInfo(connected: true)
        await server.setMeta(meta)
        await server.setCapabilities(capabilities)
        await server.seedCards([vest])
        return server
    }

    @Test func capabilitiesNameTheirRelease() {
        for flag in [Capability.reviewSuggestions, Capability.structuredReview, Capability.careSymbols, Capability.purchaseReread] {
            #expect(Capability.minimumVersion(flag) == "0.3.18")
            #expect(DemoData.capabilities.contains(flag))
            #expect(!DemoData.capabilities0317.contains(flag))
        }
    }

    /// Heather's screenshot: the Lands' End vest showed no brand, size, color, material or care.
    @Test func landsEndVestArrivesPrefilled() async throws {
        let server = await Self.server(DemoData.capabilities)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.meta.reviewVocabulary?.kinds.isEmpty == false)
        let card = try #require(h.store.purchaseCard("le1"))
        #expect(card.reviewFields?["brand"] == ReviewField(value: "Lands' End", source: "store"))
        let (values, sources) = try #require(card.reviewStructured).values.start
        #expect(values.kind == "outerwear" && sources["kind"] == "name")
        #expect(values.size == ReviewSize(system: "letter", label: "XL", length: "tall"))
        #expect(values.colors.first?.family == "green" && values.colors.first?.name == "Estate Green")
        #expect(values.shape["sleeve_length"] == "sleeveless")
        #expect(values.careSymbols == ["w30", "gentle", "tlow"])
        await h.stop()
    }

    @Test func structuredReviewSavesPickedValues() async throws {
        let server = await Self.server(DemoData.capabilities)
        let h = try await Harness(server: server)
        try await h.start()
        let vocab = try #require(h.store.meta.reviewVocabulary)
        var state = PurchaseReviewState(card: try #require(h.store.purchaseCard("le1")), isMember: false, me: "person.alex")
        state.tapShade("forest")
        state.tapMaterial("polyester", max: vocab.materials.max)
        state.tapMaterial("down", max: vocab.materials.max)
        state.tapCare("nobleach", vocabulary: vocab)
        let reply = try await h.engine.call(state.command)
        let garment = try reply.decode(Garment.self)
        #expect(garment.brand == "Lands' End")
        #expect(garment.size?.label == "XL Tall")
        #expect(garment.description?.colors?.first?.name == "Estate Green")
        #expect(garment.description?.material == ["polyester", "down"])
        #expect(garment.description?.sleeveLength == "sleeveless")
        #expect(garment.v3.care?.isEmpty == false, "the care words are written from the symbols")
        await h.stop()
    }

    @Test func contradictingCareIsRefused() async throws {
        let server = await Self.server(DemoData.capabilities)
        let h = try await Harness(server: server)
        try await h.start()
        var state = PurchaseReviewState(card: try #require(h.store.purchaseCard("le1")), isMember: false, me: nil)
        state.structured?.careSymbols = ["nowash", "w30"]
        do {
            _ = try await h.engine.call(state.command)
            Issue.record("expected invalid_review_value")
        } catch { #expect(WasherParityTests.code(error) == "invalid_review_value") }
        await h.stop()
    }

    /// 0.3.17 and older: no vocabulary, no `review_structured`, the plain text boxes.
    @Test func olderServersKeepTheTextBoxes() async throws {
        let server = await Self.server(DemoData.capabilities0317)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.meta.reviewVocabulary == nil)
        let card = try #require(h.store.purchaseCard("le1"))
        #expect(card.reviewStructured == nil && card.reviewFields?["brand"] == nil)
        let state = PurchaseReviewState(card: card, isMember: false, me: nil)
        #expect(state.structured == nil && state.command.params["review"] == nil)
        await h.stop()
    }

    @Test func rereadIsForAdmins() async throws {
        let server = await Self.server(DemoData.capabilities)
        let h = try await Harness(server: server)
        try await h.start()
        let reply = try await h.engine.call(.purchaseReread(["le1"]))
        #expect(reply["found"]?.intValue == 1)
        #expect(await server.rereadCount == 1)
        await h.stop()
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        do {
            _ = try await member.engine.call(.purchaseReread(["le1"]))
            Issue.record("expected unauthorized")
        } catch { #expect(WasherParityTests.code(error) == "unauthorized") }
        await member.stop()
    }
}
