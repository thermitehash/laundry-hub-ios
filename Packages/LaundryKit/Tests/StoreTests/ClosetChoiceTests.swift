import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// App 1.14: a garment's page offers its owner's closet only.
@Suite("Closets offered on a garment's page", .serialized)
@MainActor
struct ClosetChoiceTests {
    @Test func ownersClosetOnlyUnlessThereIsNone() async throws {
        let h = try await Harness(server: await V0320Tests.server())
        try await h.start()
        let all = h.store.closets.map(\.id)
        #expect(all.count >= 2)
        var garment = try #require(h.store.garment("u1"))
        #expect(garment.owner == "person.alex")
        // The owner has no closet: every closet, so it can still be moved.
        #expect(h.store.closetChoices(for: garment).map(\.id) == all)

        _ = try await h.engine.call(.closetAssign(Station.closet2, people: ["person.alex"]))
        try await h.until("assigned") { h.store.closets.last?.people == ["person.alex"] }
        #expect(h.store.closetChoices(for: garment).map(\.id) == [Station.closet2])
        // Where it is now doesn't change what's offered.
        garment.location = Station.closet1
        #expect(h.store.closetChoices(for: garment).map(\.id) == [Station.closet2])
        // No owner: every closet.
        garment.owner = nil
        #expect(h.store.closetChoices(for: garment).map(\.id) == all)
        await h.stop()
    }
}
