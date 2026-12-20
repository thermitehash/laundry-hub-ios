import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.17 (capability `if_rev_all`): every write accepts `if_rev`.
/// On 0.3.16, "Tried — returning" failed with "not a valid option at 'if_rev'".
@Suite("Server 0.3.17: if_rev on every write", .serialized)
@MainActor
struct V0317Tests {
    static let card = PurchaseCard(id: "c1", store: "Zappos", storeKey: "zappos", orderDate: "2026-12-12", currency: "USD",
                                   name: "Alegria Paloma", brand: "Alegria", size: "EU 44", unitPrice: 140,
                                   owner: "person.alex")

    static func server(_ capabilities: [String]) async -> FakeHAServer {
        let server = await Harness.smallServer()
        var meta = await server.meta
        meta.purchases = PurchasesInfo(connected: true)
        await server.setMeta(meta)
        await server.setCapabilities(capabilities)
        await server.seedCards([card])
        return server
    }

    @Test func capabilityNamesItsRelease() {
        #expect(Capability.minimumVersion(Capability.ifRevAll) == "0.3.17")
        #expect(DemoData.capabilities.contains(Capability.ifRevAll))
        #expect(!DemoData.capabilities0316.contains(Capability.ifRevAll))
        #expect(LaundryCommand.revNeedsIfRevAll.contains("tryon/from_card"))
    }

    /// Heather's bug: on 0.3.16 the app sends Tried — returning without `if_rev`, and it saves.
    @Test func triedReturningSavesOnA0316Server() async throws {
        let server = await Self.server(DemoData.capabilities0316)
        let h = try await Harness(server: server)
        try await h.start()
        var failed: [String] = []
        h.engine.onWriteFailed = { failed.append($0) }
        h.engine.perform(.tryonFromCard("c1"), label: "adding Alegria Paloma to Tried & returned")
        try await h.until("sent") { h.store.outboxCount == 0 }
        let sent = try #require(await server.commandLog.last { $0.name == "tryon/from_card" })
        #expect(sent.ifRev == nil, "0.3.16 refuses if_rev here")
        #expect(h.store.banners.isEmpty && failed.isEmpty)
        #expect(h.store.purchaseCard("c1")?.isWaiting == false)
        await h.stop()
    }

    /// The FakeHA server refuses if_rev like 0.3.16 did, so a regression would show here.
    @Test func a0316ServerRefusesIfRevOnTheseWrites() async throws {
        let server = await Self.server(DemoData.capabilities0316)
        let h = try await Harness(server: server)
        try await h.start()
        do {
            _ = try await h.engine.call(LaundryCommand.tryonFromCard("c1").withIfRev(1))
            Issue.record("expected invalid_format")
        } catch { #expect(WasherParityTests.code(error) == "invalid_format") }
        await h.stop()
    }

    @Test func a0317ServerGetsTheCardsRev() async throws {
        let server = await Self.server(DemoData.capabilities)
        let h = try await Harness(server: server)
        try await h.start()
        let rev = try #require(h.store.purchaseCard("c1")?.rev)
        h.engine.perform(.tryonFromCard("c1"), label: "adding Alegria Paloma to Tried & returned")
        try await h.until("sent") { h.store.outboxCount == 0 }
        let sent = try #require(await server.commandLog.last { $0.name == "tryon/from_card" })
        #expect(sent.ifRev == rev)
        #expect(h.store.banners.isEmpty)
        await h.stop()
    }

    /// A refused write drops its local change and tells the app, which takes down
    /// the "Added to Tried & returned" toast.
    @Test func aRefusedWriteReportsItself() async throws {
        let server = await Self.server(DemoData.capabilities)
        await server.forceError("tryon/from_card", code: "invalid_format")
        let h = try await Harness(server: server)
        try await h.start()
        var failed: [String] = []
        h.engine.onWriteFailed = { failed.append($0) }
        h.engine.perform(.tryonFromCard("c1"), label: "adding Alegria Paloma to Tried & returned")
        try await h.until("refused") { h.store.outboxCount == 0 && !failed.isEmpty }
        #expect(failed == ["adding Alegria Paloma to Tried & returned"])
        #expect(h.store.banners.contains { $0.kind == .error })
        #expect(h.store.purchaseCard("c1")?.isWaiting == true, "the card comes back")
        await h.stop()
    }
}
