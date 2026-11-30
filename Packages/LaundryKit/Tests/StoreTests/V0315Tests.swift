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

    @Test func stepsComeFromTheServerField() {
        func g(_ state: String, _ location: String? = nil, flow: String?, toPutAway: Bool = false,
               lifecycle: String = "active") -> Garment {
            var garment = Garment(id: UUID().uuidString, uids: [], name: "x", owner: "person.alex", washBin: "darks",
                                  dryType: "hang", state: state, location: location, lifecycle: lifecycle)
            garment.v3.flow = flow
            garment.v3.toPutAway = toPutAway
            return garment
        }
        // The app reads `flow`, even where flow.py's current rules would say otherwise.
        #expect(g("wearing", flow: "closet").flowStep == .closet, "a future server mapping wins")
        #expect(g("put_away", "laundry", flow: "drying", toPutAway: true).isToPutAway)
        #expect(g("new", flow: "untracked").flowStep == nil)
        #expect(g("in_wash", flow: nil).flowStep == nil, "no field (older server): no step")
        let counts = FlowCounts(garments: [g("wearing", flow: "standby"), g("in_wash", flow: "bin"), g("drying", flow: "drying"),
                                           g("put_away", "laundry", flow: "drying", toPutAway: true),
                                           g("put_away", "closet_2", flow: "closet"), g("new", flow: "untracked"),
                                           g("put_away", "closet_1", flow: nil, lifecycle: "sold")])
        #expect(counts == FlowCounts(standby: 1, bin: 1, drying: 2, dryingPutAway: 1, closet: 1, untracked: 1))
        #expect(counts[.drying] == 2, "drying includes to put away")
    }

    /// flow.py's rules survive only as the optimistic guess for offline edits.
    @Test func predictionFollowsFlowPyForOfflineEdits() {
        func g(_ state: String, _ location: String? = nil, lifecycle: String = "active") -> Garment {
            Garment(id: "x", uids: [], name: "x", owner: "person.alex", washBin: "darks", dryType: "hang",
                    state: state, location: location, lifecycle: lifecycle)
        }
        #expect(g("wearing").predictedFlow == "standby")
        #expect(g("in_wash", "laundry").predictedFlow == "bin")
        #expect(g("drying", "laundry").predictedFlow == "drying")
        #expect(g("put_away", "laundry").predictedFlow == "drying" && g("put_away", "laundry").predictedToPutAway)
        #expect(g("put_away", "closet_1").predictedFlow == "closet" && g("put_away", nil).predictedFlow == "closet")
        #expect(g("new").predictedFlow == "untracked" && g("put_away", lifecycle: "donated").predictedFlow == nil)
        // A queued tap stamps the guess; untouched garments keep the server's value.
        var state = CatalogState()
        var moved = g("put_away", "closet_1")
        moved.v3.flow = "closet"
        moved.uids = ["04AA"]
        var other = g("in_wash", "laundry")
        other.id = "y"
        other.v3.flow = "standby"  // what the server said, whatever the rules think
        state.garments = ["x": moved, "y": other]
        LocalMutation.apply(LaundryCommand.tap(uid: "04AA", deviceName: "Test", action: "in_wash:darks"), to: &state)
        #expect(state.garments["x"]?.v3.flow == "bin", "optimistic until the server answers")
        #expect(state.garments["y"]?.v3.flow == "standby", "not moved: the server's value stays")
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
        #expect(counts == h.store.meta.flow)
        // Counting the garments' server `flow` fields gives exactly data.flow.
        let mine = h.store.garments.filter { $0.owner == "person.alex" }
        #expect(FlowCounts(garments: mine) == h.store.meta.flow, "garments' server fields = data.flow")
        #expect(counts.standby == 1 && counts.drying == 2 && counts.dryingPutAway == 1 && counts.bin == 2)
        #expect(h.store.garments.filter(\.isActive).allSatisfy { $0.v3.flow != nil }, "every active garment carries `flow`")
        await h.stop()
        // A member: their own garments only.
        let sam = try await Harness(token: "sam-token", server: server)
        try await sam.start()
        let samCounts = try #require(sam.store.flowCounts)
        #expect(samCounts == sam.store.meta.flow)
        #expect(FlowCounts(garments: sam.store.garments.filter { $0.owner == "person.sam" }) == sam.store.meta.flow)
        #expect(sam.store.garments.allSatisfy { $0.owner == "person.sam" }, "a member only has their own")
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

    @Test func aServerMappingChangeIsFollowed() async throws {
        let server = await Self.demo()
        let h = try await Harness(token: "demo", server: server)
        try await h.start()
        let before = try #require(h.store.flowCounts)
        let cardigan = try #require(h.store.garments.first { $0.name == "Navy cardigan" })
        #expect(cardigan.flowStep == .closet)
        // The server starts putting this (still put away in Closet 1) on the standby pile.
        await server.setFlowOverride(cardigan.id, "standby")
        try await h.until("server's step") { h.store.garment(cardigan.id)?.flowStep == .standby }
        #expect(h.store.garment(cardigan.id)?.state == GarmentState.putAway.rawValue, "state unchanged; only the mapping")
        #expect(h.store.flowCounts?.standby == before.standby + 1 && h.store.flowCounts?.closet == before.closet - 1)
        #expect(h.store.query.filtered(.flow(.standby, owner: "person.alex")).contains { $0.id == cardigan.id })
        // A full read agrees.
        try await h.engine.fullRead()
        #expect(h.store.flowCounts == h.store.meta.flow && h.store.meta.flow?.standby == before.standby + 1)
        await h.stop()
    }

    @Test func dataFlowIsUsedWhileCurrent() async throws {
        let h = try await Harness(token: "demo", server: await Self.demo())
        try await h.start()
        let store = h.store
        // A full read whose data.flow says something the garments don't (as a newer server might).
        var meta = store.meta
        meta.flow = FlowCounts(standby: 9, bin: 9, drying: 9, dryingPutAway: 1, closet: 9, untracked: 3)
        store.replaceAll(with: Snapshot(rev: store.rev ?? 0, garments: store.garments, washBins: store.washBins,
                                        dryTypes: store.dryTypes, unknownTags: [], meta: meta))
        #expect(store.flowCounts == meta.flow, "data.flow while the garments haven't moved")
        // A garment moves (a `changes` pass): data.flow is stale, so count the server fields.
        var g = try #require(store.garments.first { $0.owner == "person.alex" && $0.flowStep == .closet })
        g.state = GarmentState.inWash.rawValue
        g.location = Station.laundry
        g.v3.flow = "bin"
        g.rev = (g.rev ?? 0) + 1
        store.apply(Changes(rev: (store.rev ?? 0) + 1, garments: [g]))
        let counted = FlowCounts(garments: store.garments.filter { $0.owner == "person.alex" })
        #expect(store.flowCounts == counted && store.flowCounts?.bin != 9)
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
