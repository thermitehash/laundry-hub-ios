import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.15 (app 1.6): the progress flow, Standby pile → Laundry bin →
/// Drying → Closet, for the signed-in person's own garments (capability `flow`).
@Suite("Server 0.3.15: progress flow", .serialized)
@MainActor
struct V0315Tests {
    static func demo() async -> FakeHAServer { await DemoData.server() }

    // MARK: The mapping (flow.py)

    @Test func stepsFollowFlowPy() {
        func g(_ state: String, _ location: String? = nil, lifecycle: String = "active") -> Garment {
            Garment(id: UUID().uuidString, uids: [], name: "x", owner: "person.alex", washBin: "darks", dryType: "hang",
                    state: state, location: location, lifecycle: lifecycle)
        }
        #expect(g("wearing").flowStep == .standby)
        #expect(g("in_wash", "laundry").flowStep == .bin)
        #expect(g("drying", "laundry").flowStep == .drying)
        #expect(g("put_away", "laundry").flowStep == .drying && g("put_away", "laundry").isToPutAway)
        #expect(g("put_away", "closet_1").flowStep == .closet && !g("put_away", "closet_1").isToPutAway)
        #expect(g("put_away", nil).flowStep == .closet, "put away by hand")
        #expect(g("new").flowStep == nil, "untracked")
        #expect(g("put_away", "closet_1", lifecycle: "donated").flowStep == nil, "archived isn't counted")
        let counts = FlowCounts(garments: [g("wearing"), g("in_wash"), g("drying"), g("put_away", "laundry"),
                                           g("put_away", "closet_2"), g("new"), g("put_away", "closet_1", lifecycle: "sold")])
        #expect(counts == FlowCounts(standby: 1, bin: 1, drying: 2, dryingPutAway: 1, closet: 1, untracked: 1))
        #expect(counts[.drying] == 2, "drying includes to put away")
    }

    @Test func capabilityAndDecoding() throws {
        #expect(Capability.minimumVersion(Capability.flow) == "0.3.15")
        #expect(Permissions(role: .admin, owner: nil, capabilities: ["flow"], wardrobeEnabled: true).hasFlow)
        #expect(!LaundryCommand.garmentList(state: "bin").isMutating)
        let meta = try JSONValue.parse(Data(#"{"flow":{"standby":1,"bin":2,"drying":3,"drying_put_away":1,"closet":4,"untracked":0}}"#.utf8))
            .decode(SnapshotMeta.self)
        #expect(meta.flow == FlowCounts(standby: 1, bin: 2, drying: 3, dryingPutAway: 1, closet: 4))
        #expect(try JSONValue.parse(Data(#"{"flow":null}"#.utf8)).decode(SnapshotMeta.self).flow == nil)
    }

    // MARK: The store

    @Test func ownGarmentsOnlyAndAgreesWithTheServer() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["flow"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let counts = try #require(h.store.flowCounts, "an admin linked to a person sees the flow")
        #expect(counts == h.store.meta.flow, "counted locally = data.flow")
        #expect(counts.standby == 1 && counts.drying == 2 && counts.dryingPutAway == 1 && counts.bin == 2)
        // Every garment's server `flow` matches the app's mapping.
        for g in h.store.garments where g.isActive {
            #expect(g.v3.flow == (g.flowStep?.rawValue ?? "untracked"), "\(g.name)")
            #expect(g.v3.toPutAway == g.isToPutAway)
        }
        await h.stop()
        // A member: their own garments only.
        let sam = try await Harness(token: "sam-token", server: server)
        try await sam.start()
        let samCounts = try #require(sam.store.flowCounts)
        let samGarments = await server.garments.values.filter { $0.owner == "person.sam" }
        #expect(samCounts == FlowCounts(garments: samGarments) && samCounts == sam.store.meta.flow)
        await sam.stop()
    }

    @Test func hiddenWithoutAPersonOrOnOlderServers() async throws {
        let server = await Self.demo()
        let admin = try await Harness(server: server)  // admin-token: no person
        try await admin.start()
        #expect(admin.store.meta.flow == nil && admin.store.flowCounts == nil, "data.flow is null without a person")
        await admin.stop()
        await DemoData.applyScenario(["v0314"], to: server)
        let old = try await Harness(token: "demo", server: server)
        try await old.start()
        #expect(old.store.flowCounts == nil, "0.3.14 has no flow")
        await old.stop()
    }

    @Test func countsMoveLiveWithChangesAndOfflineEdits() async throws {
        let server = await Self.demo()
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let before = try #require(h.store.flowCounts)
        // A station tap elsewhere: the `changed` push and a `changes` read, no full `data`.
        let cardigan = try #require(h.store.garments.first { $0.name == "Navy cardigan" })
        await server.clearLog()
        await server.externalEdit(cardigan.id) { $0.state = GarmentState.inWash.rawValue; $0.location = Station.laundry }
        try await h.until("live") { h.store.flowCounts?.bin == before.bin + 1 }
        #expect(h.store.flowCounts?.closet == before.closet - 1)
        #expect(await !h.server.commandLog.contains { $0.name == "data" }, "moved by changes alone")
        // Offline: a phone tap moves it at once.
        await h.engine.suspend()
        h.engine.applyTap(uid: cardigan.uids[0], action: TapAction(id: "put_away:closet_1"))
        #expect(h.store.flowCounts?.closet == before.closet && h.store.flowCounts?.bin == before.bin)
        await h.stop()
    }

    @Test func garmentListFiltersByStep() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["flow"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let drying = try await h.engine.call(.garmentList(state: "drying"))
        let names = (drying["garments"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        #expect(names.count == 2 && names == names.sorted { $0.lowercased() < $1.lowercased() })
        #expect(try drying["flow"]?.decode(FlowCounts.self) == h.store.flowCounts)
        let all = try await h.engine.call(.garmentList())["garments"]?.arrayValue ?? []
        #expect(all.allSatisfy { $0["owner"]?.stringValue == "person.alex" }, "admins get only their own")
        do {
            _ = try await h.engine.call(.garmentList(state: "wardrobe"))
            Issue.record("expected invalid_format")
        } catch { #expect(WasherParityTests.code(error) == "invalid_format") }
        await h.stop()
    }

    // MARK: The Closet filter

    @Test func closetFilterShowsOneOwnersStep() async throws {
        let server = await Self.demo()
        await DemoData.applyScenario(["flow"], to: server)
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let query = h.store.query
        let drying = query.filtered(.flow(.drying, owner: "person.alex"))
        #expect(drying.count == 2 && drying.allSatisfy { $0.owner == "person.alex" && $0.flowStep == .drying })
        #expect(drying.filter(\.isToPutAway).count == 1)
        let samsDrying = h.store.garments.filter { $0.owner == "person.sam" && $0.flowStep == .drying }
        #expect(!samsDrying.isEmpty && query.filtered(.flow(.drying, owner: "person.alex")).allSatisfy { $0.owner != "person.sam" })
        #expect(!ClosetFilters.flow(.bin, owner: "person.alex").isEmpty)
        await h.stop()
    }
}
