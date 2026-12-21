import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.20 (app 1.13): the standby pile by hand for any garment
/// (`standby_manual`), and closets assigned to people as their default closet
/// (`closet_people`).
@Suite("Server 0.3.20: standby by hand, whose closet", .serialized)
@MainActor
struct V0320Tests {
    static func server(_ capabilities: [String] = DemoData.capabilities) async -> FakeHAServer {
        let server = await V0319Tests.server(capabilities)
        await server.setIntegrationVersion("0.3.20")
        return server
    }

    @Test func capabilitiesNameTheirRelease() {
        for flag in [Capability.closetPeople, Capability.standbyManual] {
            #expect(Capability.minimumVersion(flag) == "0.3.20")
            #expect(DemoData.capabilities.contains(flag))
            #expect(!DemoData.capabilities0319.contains(flag))
        }
    }

    @Test func olderServerHasNeither() async throws {
        let h = try await Harness(server: await Self.server(DemoData.capabilities0319))
        try await h.start()
        let scarf = try #require(h.store.garment("u1"))
        #expect(!h.store.permissions.canStandby(scarf))
        #expect(!h.store.permissions.canAssignClosets)
        await h.stop()
    }

    @Test func untaggedStandbyAndBack() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let scarf = try #require(h.store.garment("u1"))
        #expect(h.store.permissions.canStandby(scarf))
        h.engine.perform(.standby("u1"), label: "Wool scarf on the standby pile")
        // Shown at once, then confirmed by the server.
        try await h.until("on the pile") { h.store.garment("u1")?.v3.out?.pile == true }
        let out = try #require(h.store.garment("u1"))
        #expect(out.isOut && out.predictedFlow == "standby")
        #expect(!h.store.permissions.canStandby(out), "already on the pile")
        try await h.until("synced") { h.store.outboxCount == 0 }

        h.engine.perform(.manualState("u1", "to_laundry"), label: "Wool scarf to laundry")
        try await h.until("in the wash") { h.store.garment("u1")?.garmentState == .inWash }
        #expect(h.store.garment("u1")?.v3.out == nil)
        await h.stop()
    }

    @Test func assignPeopleAndBackToTheirCloset() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.canAssignClosets)
        _ = try await h.engine.call(.closetAssign(Station.closet2, people: ["person.alex"]))
        try await h.until("assigned") { h.store.closets.last?.people == ["person.alex"] }
        #expect(h.store.closets.first?.people == [])

        // Moving Alex elsewhere takes them off Closet 2.
        _ = try await h.engine.call(.closetAssign(Station.closet1, people: ["person.alex"]))
        try await h.until("moved") { h.store.closets.first?.people == ["person.alex"] && h.store.closets.last?.people == [] }
        _ = try await h.engine.call(.closetAssign(Station.closet1, people: []))
        try await h.until("cleared") { h.store.closets.allSatisfy(\.people.isEmpty) }
        _ = try await h.engine.call(.closetAssign(Station.closet2, people: ["person.alex"]))
        try await h.until("assigned again") { h.store.closets.last?.people == ["person.alex"] }

        // Untagged, out with no known closet: Back to closet uses Alex's closet.
        h.engine.perform(.standby("u1"), label: "standby")
        try await h.until("out") { h.store.garment("u1")?.isOut == true }
        h.engine.perform(.pileAction("u1", "closet"), label: "back")
        try await h.until("back in Alex's closet") {
            h.store.garment("u1")?.garmentState == .putAway && h.store.garment("u1")?.location == Station.closet2
        }
        try await h.until("synced") { h.store.outboxCount == 0 }
        #expect(h.store.garment("u1")?.location == Station.closet2)
        await #expect(throws: HAError.self) { try await h.engine.call(.closetAssign(Station.closet1, people: ["light.x"])) }
        await h.stop()
    }

    /// v0.3.21: Clean without a closet goes to the owner's closet on the server;
    /// the app sends the closet itself, so the change shows at once on 0.3.20 too.
    @Test func cleanGoesToTheOwnersCloset() async throws {
        #expect(Capability.minimumVersion(Capability.cleanToCloset) == "0.3.21")
        let h = try await Harness(server: await Self.server())
        try await h.start()
        _ = try await h.engine.call(.closetAssign(Station.closet2, people: ["person.alex"]))
        try await h.until("assigned") { h.store.closets.last?.people == ["person.alex"] }
        h.engine.perform(.manualState("u1", "to_laundry"), label: "to laundry")
        try await h.until("sent") { h.store.outboxCount == 0 }
        _ = try await h.engine.call(.manualState("u1", "put_away"))
        try await h.until("in Alex's closet") { h.store.garment("u1")?.location == Station.closet2 }
        await h.stop()
    }

    @Test func closetPeopleDecodeLeniently() throws {
        let json = #"{"id":"closet_1","type":"closet","name":"Closet 1","people":["person.alex"]}"#
        let zone = try JSONDecoder().decode(Zone.self, from: Data(json.utf8))
        #expect(zone.people == ["person.alex"])
        let old = try JSONDecoder().decode(Zone.self, from: Data(#"{"id":"b1","name":"Darks"}"#.utf8))
        #expect(old.people.isEmpty)
    }
}
