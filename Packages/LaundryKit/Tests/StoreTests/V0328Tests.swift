@testable import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.28 (app 1.15): pick what you're wearing today (`wearing_today`).
@Suite("Server 0.3.28: wearing today", .serialized)
@MainActor
struct V0328Tests {
    static let alex = "person.alex"

    static func server(_ capabilities: [String] = DemoData.capabilities) async -> FakeHAServer {
        let server = await V0319Tests.server(capabilities)
        await server.setIntegrationVersion("0.3.28")
        await server.seed(zones: [Zone(id: "darks", type: ZoneType.washBin, name: "Darks", color: [0, 0, 255])], garments: [
            Garment(id: "w1", uids: [], name: "Blue shirt", owner: alex, washBin: "darks", dryType: "hang", state: "put_away",
                    location: Station.closet1, created: HADate.string(.now)),
            Garment(id: "w2", uids: [], name: "Tan pants", owner: alex, washBin: "darks", dryType: "hang", state: "put_away",
                    location: Station.closet1, created: HADate.string(.now)),
            Garment(id: "s1", uids: [], name: "Sam's tee", owner: "person.sam", washBin: "darks", dryType: "hang", state: "put_away",
                    location: Station.closet2, created: HADate.string(.now)),
        ])
        return server
    }

    @Test func capabilityNamesItsRelease() {
        #expect(Capability.minimumVersion(Capability.wearingToday) == "0.3.28")
        #expect(DemoData.capabilities.contains(Capability.wearingToday))
        #expect(!DemoData.capabilities0321.contains(Capability.wearingToday))
        #expect(Compatibility.isKnownErrorCode("not_wearable"))
    }

    @Test func decodesTheSnapshotMap() throws {
        let json = #"{"wearing": {"person.alex": {"garment_ids": ["a", "b"], "set_at": "2026-12-22T14:00:00+00:00", "new": 1}, "person.sam": 5}}"#
        let meta = try JSONDecoder().decode(SnapshotMeta.self, from: Data(json.utf8))
        #expect(meta.wearing["person.alex"] == WearingToday(garmentIDs: ["a", "b"], setAt: "2026-12-22T14:00:00+00:00"))
        #expect(meta.wearing["person.sam"]?.garmentIDs.isEmpty ?? true, "a bad entry doesn't break the rest")
        #expect(try JSONDecoder().decode(SnapshotMeta.self, from: Data("{}".utf8)).wearing.isEmpty)
    }

    @Test func pickChangeAndClear() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.permissions.hasWearingToday)
        #expect(h.store.wearing(Self.alex) == nil)

        _ = try await h.engine.call(.setWearing(owner: Self.alex, ["w1", "w2"]))
        // The server's `changed` event may already be syncing, and then syncChanges() returns at once: wait.
        await h.engine.syncChanges()
        try await h.until("both are worn") { h.store.wearing(Self.alex)?.garmentIDs == ["w1", "w2"] }
        #expect(h.store.garment("w1")?.isOut == true)

        _ = try await h.engine.call(.setWearing(owner: Self.alex, ["w1"]))
        await h.engine.syncChanges()
        try await h.until("w2 is back where it was") { h.store.garment("w2")?.garmentState == .putAway }
        #expect(h.store.wearing(Self.alex)?.garmentIDs == ["w1"])

        _ = try await h.engine.call(.setWearing(owner: Self.alex, []))
        await h.engine.syncChanges()
        #expect(h.store.wearing(Self.alex) == nil)
        try await h.until("w1 is back in its closet") { h.store.garment("w1")?.location == Station.closet1 }
        await h.stop()
    }

    @Test func aPickMadeOnThePanelShowsAndEnds() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let panel = FakeHAServer.User(token: "panel", role: .admin)
        _ = try await h.server.handle(.setWearing(owner: Self.alex, ["w1"]), user: panel)
        await h.engine.refreshWearing()
        await h.engine.syncChanges()
        try await h.until("the panel's pick shows") { h.store.wearing(Self.alex)?.garmentIDs == ["w1"] }
        _ = try await h.server.handle(.setWearing(owner: Self.alex, []), user: panel)
        await h.engine.refreshWearing()
        #expect(h.store.meta.wearing[Self.alex] == nil)
        await h.stop()
    }

    @Test func itEndsAtMidnightAndOnThePile() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        _ = try await h.engine.call(.setWearing(owner: Self.alex, ["w1", "w2"]))
        await h.engine.syncChanges()
        try await h.until("both are worn") { h.store.wearing(Self.alex)?.garmentIDs == ["w1", "w2"] }
        #expect(h.store.wearing(Self.alex, now: .now.addingTimeInterval(24 * 3600)) == nil, "tomorrow it's suggestions again")
        await h.server.externalEdit("w1") { g in
            g.recentTaps.append(RecentTap(time: HADate.string(.now.addingTimeInterval(5)), station: Station.laundry, event: "pile"))
        }
        await h.server.externalEdit("w2") { g in g.state = "in_wash" }
        await h.engine.syncChanges()
        try await h.until("one on the pile since, one in the wash") { h.store.wearing(Self.alex) == nil }
        await h.stop()
    }

    @Test func someoneElsesGarmentIsRefused() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        await #expect(throws: HAError.self) { _ = try await h.engine.call(.setWearing(owner: Self.alex, ["s1"])) }
        #expect(h.store.wearing(Self.alex) == nil)
        await h.stop()
    }

    @Test func olderServerNeverHearsAboutIt() async throws {
        let h = try await Harness(server: await Self.server(DemoData.capabilities0321))
        try await h.start()
        #expect(!h.store.permissions.hasWearingToday)
        await h.engine.refreshFeeds(force: true)
        let sent = await h.server.commandLog.map(\.name)
        #expect(!sent.contains("outfit_card") && !sent.contains("wearing/set"))
        await h.stop()
    }

    @Test func membersMayPickForThemselves() {
        #expect(Policy.of("wearing/set") == .read)
        #expect(Policy.of("outfit_card") == .read)
        #expect(!Permissions(role: .member, owner: Self.alex, capabilities: DemoData.capabilities, wardrobeEnabled: false).hasWearingToday)
    }
}
