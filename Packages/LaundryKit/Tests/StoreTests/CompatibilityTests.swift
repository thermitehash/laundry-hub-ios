import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Item 5: tell the user when an update is needed instead of breaking.
@Suite("Compatibility against the fake server", .serialized)
@MainActor
struct CompatibilityTests {
    /// Connects and waits for the verdict (the incompatible paths never get data).
    func connect(_ h: Harness) async throws {
        h.engine.start()
        try await h.until("checked") { h.store.apiInfo != nil }
    }

    @Test func newerAPIVersionShowsAppUpdateAndStopsReadsAndWrites() async throws {
        let h = try await Harness()
        await h.server.setAPIVersion(2)
        h.store.enqueue(.updateGarment("g1", ["name": "Queued"]), label: "an edit")
        try await connect(h)
        if case .appTooOld = h.engine.compatibility {} else { Issue.record("got \(h.engine.compatibility)") }
        try await Task.sleep(for: .milliseconds(100))
        let log = await h.server.commandLog.map(\.name)
        #expect(!log.contains("data") && !log.contains("changes") && !log.contains("garment/update"))
        #expect(h.store.outboxCount == 1, "queued writes are kept for after the update")
        h.engine.stop()
    }

    @Test func clientTooOldFromHello() async throws {
        let h = try await Harness()
        await h.server.setCapabilities(["changes", "if_rev", "phone_tap", "hello"])
        await h.server.setMinClient(300)
        h.engine.clientBuild = 200
        try await connect(h)
        #expect(h.engine.compatibility == .appTooOld(serverAPIVersion: 1, serverVersion: "0.2.5", minClient: 300))
        #expect(await h.server.commandLog.contains { $0.name == "hello" })
        h.engine.stop()
    }

    @Test func serverTooOldFromHello() async throws {
        let h = try await Harness()
        await h.server.setCapabilities(["changes", "if_rev", "hello"])
        await h.server.setAPIVersionsSupported([0])
        try await connect(h)
        if case .serverTooOld = h.engine.compatibility {} else { Issue.record("got \(h.engine.compatibility)") }
        h.engine.stop()
    }

    @Test func v025WithoutHelloIsCompatible() async throws {
        let h = try await Harness()
        try await h.start()
        #expect(h.engine.compatibility == .compatible)
        #expect(await !h.server.commandLog.contains { $0.name == "hello" })
        await h.stop()
    }

    @Test func retryAfterServerUpdateRecovers() async throws {
        let h = try await Harness()
        await h.server.setAPIVersion(2)
        try await connect(h)
        #expect(!h.engine.compatibility.isCompatible)
        await h.server.setAPIVersion(1)
        await h.engine.recheck()
        try await h.until("recovered") { h.engine.compatibility.isCompatible && h.store.hasData && h.engine.isListening }
        await h.stop()
    }

    @Test func unknownErrorCodeShowsBannerAndKeepsWorking() async throws {
        let h = try await Harness()
        try await h.start()
        await h.server.forceError("garment/update", code: "quantum_entangled")
        h.engine.perform(.updateGarment("g1", ["name": "Nope"]), label: "your edit to Navy cardigan")
        try await h.until("banner") { h.store.banners.contains { $0.message == "Some features need an app update." } }
        #expect(h.store.garment("g1")?.name == "Navy cardigan", "the refused edit is rolled back")
        // Everything else still works.
        let outcome = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(outcome.garment?.id == "g1" && !outcome.offline)
        await h.stop()
    }

    @Test func integrationVersionChangeMidSessionRechecks() async throws {
        let h = try await Harness()
        try await h.start()
        await h.server.setAPIVersion(2)
        await h.server.announceIntegrationVersion("0.4.0")
        try await h.until("rechecked") { !h.engine.compatibility.isCompatible }
        if case .appTooOld(_, let version, _) = h.engine.compatibility { #expect(version == "0.4.0") }
        await h.stop()
    }
}

@Suite("Purchase groups and assignment (v0.2.6)", .serialized)
@MainActor
struct PurchaseGroupTests {
    static func server() async -> FakeHAServer {
        let server = await Harness.smallServer()
        await server.setMeta(SnapshotMeta(wardrobe: WardrobeInfo(enabled: true), taxonomy: .standard,
                                          purchases: PurchasesInfo(connected: true),
                                          persons: [Person(entityID: "person.alex", name: "Alex")]))
        await server.setCapabilities(["changes", "if_rev", "phone_tap", "purchases", "purchase_groups", "purchase_assign"])
        await server.seedCards([
            PurchaseCard(id: "c1", store: "Uniqlo", orderDate: "2026-11-20", name: "Oxford shirt", quantity: 3, unitPrice: 29.9),
            PurchaseCard(id: "c2", store: "Uniqlo", orderDate: "2026-11-25", name: "Oxford shirt", quantity: 1, unitPrice: 29.9),
        ])
        return server
    }

    @Test func quantitySplitMergeAndMultiMatch() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.waitingCards.count == 2)
        _ = try await h.engine.call(.setPurchaseQuantity("c1", 4))
        try await h.until("quantity") { h.store.purchaseCard("c1")?.quantity == 4 && h.store.purchaseCard("c1")?.quantityLocked == true }
        _ = try await h.engine.call(.mergePurchases(["c1", "c2"]))
        try await h.until("merged") { h.store.purchaseCard("c2") == nil && h.store.purchaseCard("c1")?.units == 5 }
        #expect(h.store.purchaseCard("c1")?.history.isEmpty == false)
        _ = try await h.engine.call(.splitPurchase("c1", quantity: 2))
        try await h.until("split") { h.store.waitingCards.count == 2 && h.store.purchaseCard("c1")?.units == 3 }
        // Match units one at a time; the card leaves the inbox when all are matched.
        _ = try await h.engine.call(.setPurchaseQuantity("c1", 2))
        _ = try await h.engine.call(.matchPurchase(card: "c1", garment: "g1"))
        try await h.until("one unit") { h.store.purchaseCard("c1")?.garmentIDs == ["g1"] }
        #expect(h.store.purchaseCard("c1")?.isWaiting == true)
        _ = try await h.engine.call(.matchPurchase(card: "c1", garment: "g2"))
        try await h.until("matched") { h.store.purchaseCard("c1")?.isWaiting == false }
        await h.stop()
    }

    @Test func membersSeeAndMatchOnlyCardsAssignedToThem() async throws {
        let server = await Self.server()
        let admin = try await Harness(server: server)
        try await admin.start()
        _ = try await admin.engine.call(.assignPurchases(["c1"], owner: "person.alex"))
        await admin.stop()

        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.waitingCards.map(\.id) == ["c1"])
        #expect(member.store.permissions.allows(.matchPurchase(card: "c1", garment: "g1"), card: member.store.purchaseCard("c1")))
        _ = try await member.engine.call(.matchPurchase(card: "c1", garment: "g1"))
        try await member.until("member matched") { member.store.purchaseCard("c1")?.garmentIDs == ["g1"] }
        // Not their card: refused by the server too.
        await #expect(throws: HAError.self) { try await member.engine.call(.matchPurchase(card: "c2", garment: "g1")) }
        await member.stop()
    }
}
