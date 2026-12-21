import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.19 (app 1.12): add, rename and delete closets and wash bins,
/// with everything inside moved first; untagged garments moved to a closet by hand
/// (capabilities `manage_closets`, `manage_bins`).
@Suite("Server 0.3.19: closets and wash bins", .serialized)
@MainActor
struct V0319Tests {
    static func server(_ capabilities: [String] = DemoData.capabilities) async -> FakeHAServer {
        let server = await Harness.smallServer()
        await server.setCapabilities(capabilities)
        await server.setIntegrationVersion("0.3.19")
        await server.seed(
            zones: [Zone(id: "lights", type: ZoneType.washBin, name: "Lights & whites", color: [230, 230, 230])],
            garments: [Garment(id: "u1", uids: [], name: "Wool scarf", owner: "person.alex", washBin: "darks",
                               dryType: "hang", state: "put_away", location: nil, created: HADate.string(.now))]
        )
        return server
    }

    @Test func capabilitiesNameTheirRelease() {
        for flag in [Capability.manageClosets, Capability.manageBins] {
            #expect(Capability.minimumVersion(flag) == "0.3.19")
            #expect(DemoData.capabilities.contains(flag))
            #expect(!DemoData.capabilities0318.contains(flag))
        }
    }

    @Test func olderServerKeepsTheTwoClosets() async throws {
        let h = try await Harness(server: await Self.server(DemoData.capabilities0318))
        try await h.start()
        #expect(h.store.closets.map(\.id) == Station.defaultClosets)
        #expect(!h.store.permissions.canManageClosets && !h.store.permissions.canManageBins)
        #expect(!h.store.permissions.hasManageClosets, "no Move row for untagged garments")
        await h.stop()
    }

    @Test func addRenameAndDeleteACloset() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.canManageClosets)
        #expect(h.store.closets.map(\.name) == ["Closet 1", "Closet 2"])

        let added = try await h.engine.call(.closetCreate(name: "  Hall   closet "))
        let id = try #require(added["id"]?.stringValue)
        #expect(Station.isCloset(id))
        try await h.until("added") { h.store.closets.contains { $0.id == id } }
        #expect(h.store.closets.last?.name == "Hall closet")

        await #expect(throws: HAError.self) { try await h.engine.call(.closetCreate(name: "hall CLOSET")) }

        _ = try await h.engine.call(.closetRename(Station.closet1, name: "Heather's closet"))
        try await h.until("renamed") { h.store.closets.first?.name == "Heather's closet" }
        #expect(h.store.garment("g1")?.placeKey == Station.closet1)

        // The cardigan is in Closet 1: deleting it needs somewhere to put it.
        await #expect(throws: HAError.self) { try await h.engine.call(.closetDelete(Station.closet1, moveTo: nil)) }
        let result = try await h.engine.call(.closetDelete(Station.closet1, moveTo: id))
        #expect(result["moved"]?.intValue == 1)
        try await h.until("deleted") { !h.store.closets.contains { $0.id == Station.closet1 } }
        try await h.until("moved") { h.store.garment("g1")?.location == id }
        #expect(h.store.closets.map(\.id) == [Station.closet2, id])
        await h.stop()
    }

    @Test func deleteToNotPutAway() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        _ = try await h.engine.call(.closetDelete(Station.closet1, moveTo: ""))
        try await h.until("deleted") { h.store.closets.count == 1 }
        let cardigan = try #require(h.store.garment("g1"))
        #expect(cardigan.location == Station.laundry, "tagged: waits in the laundry room")
        #expect(cardigan.garmentState == .putAway)
        // The last closet stays.
        await #expect(throws: HAError.self) { try await h.engine.call(.closetDelete(Station.closet2, moveTo: nil)) }
        await h.stop()
    }

    @Test func moveAnUntaggedGarmentToACloset() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.hasManageClosets)
        h.engine.perform(.manualState("u1", "put_away", closet: Station.closet2), label: "moving Wool scarf")
        // Shown at once (offline-first), then confirmed.
        #expect(h.store.garment("u1")?.location == Station.closet2)
        try await h.until("sent") { h.store.outboxCount == 0 }
        #expect(h.store.garment("u1")?.placeKey == Station.closet2)
        await #expect(throws: HAError.self) { try await h.engine.call(.manualState("u1", "to_laundry", closet: Station.closet2)) }
        await h.stop()
    }

    @Test func addRenameRecolorAndDeleteAWashBin() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.canManageBins)
        let made = try await h.engine.call(.zoneCreate(type: ZoneType.washBin, name: "Towels", color: [0, 128, 255], copyFrom: "darks"))
        let id = try #require(made["zone_id"]?.stringValue)
        try await h.until("added") { h.store.washBins.contains { $0.id == id } }
        await #expect(throws: HAError.self) {
            try await h.engine.call(.zoneCreate(type: ZoneType.washBin, name: "towels", color: [0, 0, 0], copyFrom: nil))
        }

        _ = try await h.engine.call(.zoneUpdate(id, name: "Bath towels", color: [10, 20, 30]))
        try await h.until("renamed") { h.store.zone(id)?.name == "Bath towels" }
        #expect(h.store.zone(id)?.color == [10, 20, 30])

        // Darks is used by the cardigan, the hoodie and the scarf: move them to Lights & whites.
        await #expect(throws: HAError.self) { try await h.engine.call(.zoneRemove("darks", moveTo: nil)) }
        let result = try await h.engine.call(.zoneRemove("darks", moveTo: "lights"))
        #expect(result["moved"]?.intValue == 3)
        try await h.until("removed") { h.store.zone("darks") == nil }
        #expect(h.store.garment("g1")?.washBin == "lights")
        #expect(h.store.washBins.map(\.id) == ["lights", id] || h.store.washBins.map(\.id) == [id, "lights"])
        await h.stop()
    }

    @Test func membersCannotManage() async throws {
        let h = try await Harness(token: "member-token", server: await Self.server())
        try await h.start()
        #expect(!h.store.permissions.canManageClosets && !h.store.permissions.canManageBins)
        #expect(h.store.permissions.hasManageClosets)
        await #expect(throws: HAError.self) { try await h.engine.call(.closetCreate(name: "Mine")) }
        await h.stop()
    }
}
