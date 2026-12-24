@testable import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Garments without an owner (app 1.17, Laundry Hub 0.3.10 `assign_unowned`).
@Suite("Garments without an owner", .serialized)
@MainActor
struct UnownedGarmentsTests {
    static let sam = "person.sam"

    /// w1 and w2 have no owner, s1 is Sam's; w3 has no owner either but was donated.
    static func server(_ capabilities: [String] = DemoData.capabilities) async -> FakeHAServer {
        let server = await V0328Tests.server(capabilities)
        // The small server only knows Alex; `assign_unowned` refuses anyone who isn't a person.
        var meta = await server.meta
        meta.persons.append(Person(entityID: sam, name: "Sam"))
        await server.setMeta(meta)
        await server.seed(zones: [], garments: [
            Garment(id: "w3", uids: [], name: "Old coat", owner: nil, washBin: "darks", dryType: "hang", state: "put_away",
                    location: Station.closet1, created: HADate.string(.now)),
        ])
        await server.externalEdit("w1") { $0.owner = nil }
        await server.externalEdit("w2") { $0.owner = nil }
        await server.externalEdit("w3") { $0.lifecycle = Lifecycle.donated.rawValue }
        return server
    }

    @Test func assignAllGivesOnlyActiveUnownedGarments() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.canAssignUnowned && h.store.unownedCount == 2)
        let result = try await h.engine.call(.assignUnowned(to: Self.sam))
        #expect(result["updated"]?.intValue == 2)
        try await h.until("everyone has an owner") { h.store.unownedCount == 0 && h.store.meta.unownedGarments == 0 }
        #expect(h.store.garment("w1")?.owner == Self.sam && h.store.garment("w2")?.owner == Self.sam)
        #expect(h.store.garment("w3")?.owner == nil, "donated: left alone")
        await h.stop()
    }

    @Test func oneByOneCountsDown() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(Set(h.store.query.filtered(.withoutOwner).map(\.id)) == ["w1", "w2"])
        #expect(h.store.query.count("owner", ClosetFilters.noOwner, ClosetFilters()) == 2)
        h.engine.perform(.updateGarment("w1", ["owner": .string(Self.sam)]), label: "your edit")
        #expect(h.store.unownedCount == 1, "at once, before the server answers")
        #expect(h.store.query.filtered(.withoutOwner).map(\.id) == ["w2"])
        try await h.until("sent") { h.store.outboxCount == 0 }
        #expect(h.store.unownedCount == 1)
        await h.stop()
    }

    @Test func refusals() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        await #expect(throws: HAError.self) { _ = try await h.engine.call(.assignUnowned(to: "person.nobody")) }
        #expect(h.store.unownedCount == 2)
        await h.stop()
        let member = FakeHAServer.User(token: "m", role: .member, owner: Self.sam)
        await #expect(throws: (any Error).self) { _ = try await server.handle(.assignUnowned(to: Self.sam), user: member) }
    }

    @Test func onlyAdminsOn0310() {
        let caps = DemoData.capabilities0313
        #expect(Permissions(role: .admin, owner: nil, capabilities: caps, wardrobeEnabled: true).canAssignUnowned)
        #expect(!Permissions(role: .member, owner: Self.sam, capabilities: caps, wardrobeEnabled: true).canAssignUnowned)
        #expect(!Permissions(role: .admin, owner: nil, capabilities: DemoData.capabilities039, wardrobeEnabled: true).canAssignUnowned)
    }
}
