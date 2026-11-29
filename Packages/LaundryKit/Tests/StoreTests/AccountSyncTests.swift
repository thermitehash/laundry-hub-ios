import FakeHA
import Foundation
import HAClient
import LaundryAPI
import SwiftData
import Testing
@testable import Store

/// Bug 1 (first use): sample data stayed after sign-in and the app never
/// synced. The cache now belongs to one (server URL, HA user).
@Suite("Sync: accounts, resets and migration", .serialized)
@MainActor
struct AccountSyncTests {
    /// 1.0 left sample records in the device cache with no account.
    @Test func sampleStoreThenSignInShowsOnlyRealData() async throws {
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let sample = LaundryStore(container: container)
        sample.replaceAll(with: Snapshot(
            rev: 3,
            garments: [Garment(id: "sample-1", uids: ["DEADBEEF"], name: "Sample shirt", washBin: "darks", dryType: "hang")],
            washBins: [Zone(id: "sample-bin", type: ZoneType.washBin, name: "Sample bin", color: [1, 2, 3])],
            dryTypes: [], unknownTags: [], meta: SnapshotMeta()))
        sample.enqueue(.updateGarment("sample-1", ["name": "Edited sample"]), label: "a sample edit")
        #expect(sample.accountKey == nil)

        let h = try await Harness(container: container)
        #expect(h.store.garment("sample-1") != nil, "the old cache is still there before connecting")
        try await h.start()
        let serverIDs = Set(await h.server.garments.keys)
        #expect(Set(h.store.garments.map(\.id)) == serverIDs)
        #expect(h.store.garment("sample-1") == nil)
        #expect(h.store.zone("sample-bin") == nil)
        #expect(h.store.outboxCount == 0, "another account's queued writes are dropped")
        #expect(h.store.rev == (await h.server.rev))
        #expect(h.store.accountKey == "http://fake.local:8123|user-admin-token")
        #expect(h.store.userName == "Admin")
        await h.stop()
    }

    @Test func resetReloadsEverything() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        // While away: edits, a deletion, and the server's history is trimmed
        // (an HA restore), so `changes` can only answer `reset`.
        await h.server.externalEdit("g1") { $0.name = "Renamed while away" }
        await h.server.externalDelete("g2")
        await h.server.setMinimumRev(await h.server.rev)
        try await h.start()
        try await h.until("reloaded") { h.store.garment("g1")?.name == "Renamed while away" }
        #expect(h.store.garment("g2") == nil, "deletions arrive through the full reload")
        #expect(h.store.rev == (await h.server.rev))
        #expect(await h.server.commandLog.contains { $0.name == "data" })
        await h.stop()
    }

    @Test func storedRevNewerThanServerIsAReset() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        h.store.apply(Changes(rev: 9_999))  // e.g. a cache from before an HA restore
        await h.server.externalEdit("g1") { $0.name = "Server truth" }
        await h.server.clearLog()
        try await h.start()
        try await h.until("reloaded") { h.store.rev == 9_999 ? false : h.store.garment("g1")?.name == "Server truth" }
        #expect(h.store.rev == (await h.server.rev))
        #expect(await !h.server.commandLog.contains { $0.name == "changes" }, "goes straight to a full load")
        await h.stop()
    }

    @Test func switchingUserWipesTheCache() async throws {
        let server = await Harness.smallServer()
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let admin = try await Harness(token: "admin-token", server: server, container: container)
        try await admin.start()
        #expect(admin.store.garments.count == 2)
        await admin.stop()
        admin.store.enqueue(.updateGarment("g2", ["name": "Admin's offline edit"]), label: "an edit")

        let member = try await Harness(token: "member-token", server: server, container: container)
        try await member.start()
        #expect(member.store.garments.map(\.id) == ["g1"])
        #expect(member.store.unknownTags.isEmpty)
        #expect(member.store.outboxCount == 0)
        #expect(member.store.apiInfo?.role == .member)
        await member.stop()
    }

    @Test func changingServerURLWipesTheCache() async throws {
        let server = await Harness.smallServer()
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let first = try await Harness(server: server, container: container, url: "http://fake.local:8123")
        try await first.start()
        let key = first.store.accountKey
        await first.stop()
        await server.clearLog()

        let moved = try await Harness(server: server, container: container, url: "http://192.168.1.20:8123")
        try await moved.start()
        #expect(moved.store.accountKey != key)
        #expect(moved.store.accountKey?.hasPrefix("http://192.168.1.20:8123|") == true)
        #expect(await server.commandLog.contains { $0.name == "data" }, "a new server URL gets a full load")
        await moved.stop()
    }

    @Test func sameAccountKeepsCacheAndUsesChanges() async throws {
        let server = await Harness.smallServer()
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let first = try await Harness(server: server, container: container)
        try await first.start()
        await first.stop()
        await server.clearLog()
        let again = try await Harness(server: server, container: container)
        try await again.start()
        let log = await server.commandLog.map(\.name)
        #expect(log.contains("changes"))
        #expect(!log.contains("data"))
        await again.stop()
    }

    /// Caches written before account keying (format < 2) are rebuilt once.
    @Test func oldCacheIsMigratedOnce() throws {
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let context = ModelContext(container)
        context.insert(CachedRecord(kind: .garment, recordID: "old", rev: 1,
                                    json: try JSONEncoder.laundry.encode(Garment(id: "old", uids: [], name: "Old", washBin: "x", dryType: "y"))))
        let row = SyncMetaRecord()
        row.rev = 50
        context.insert(row)
        try context.save()

        let store = LaundryStore(container: container)
        #expect(store.garment("old") == nil)
        #expect(store.rev == nil, "a full load follows")
        // A second launch doesn't wipe again.
        store.replaceAll(with: Snapshot(rev: 7, garments: [], washBins: [], dryTypes: [], unknownTags: [], meta: SnapshotMeta()))
        _ = store.claim(accountKey: "k", userName: nil)
        store.replaceAll(with: Snapshot(rev: 7, garments: [], washBins: [], dryTypes: [], unknownTags: [], meta: SnapshotMeta()))
        let reopened = LaundryStore(container: container)
        #expect(reopened.rev == 7)
        #expect(reopened.accountKey == "k")
    }

    @Test func previewContainerNeverTouchesDisk() throws {
        let container = try CacheSchema.previewContainer()
        let inMemory = container.configurations.allSatisfy { $0.isStoredInMemoryOnly }
        #expect(inMemory)
    }

    @Test func resetLocalDataReloads() async throws {
        let h = try await Harness()
        try await h.start()
        h.store.enqueue(.updateGarment("g1", ["name": "Local"]), label: "an edit")
        await h.engine.suspend()
        await h.server.clearLog()
        await h.engine.resetLocalData()
        try await h.until("reloaded") { h.store.hasData && h.engine.isListening }
        #expect(h.store.outboxCount == 0)
        #expect(await h.server.commandLog.contains { $0.name == "data" })
        await h.stop()
    }

    /// A `changes` reply can finish decoding after a newer write's result was
    /// applied (seen as a flaky if_rev conflict in UntaggedTests under load).
    /// The older copy must not replace the newer one.
    @Test func lateChangesReplyNeverRollsARecordBack() async throws {
        let h = try await Harness()
        try await h.start()
        var newer = try #require(h.store.garment("g1"))
        let older = newer
        newer.name = "Renamed"
        newer.rev = (older.rev ?? 0) + 1
        h.store.upsert(newer)
        h.store.apply(Changes(rev: older.rev ?? 0, garments: [older]))
        #expect(h.store.garment("g1")?.name == "Renamed" && h.store.garment("g1")?.rev == newer.rev)
        // Same rev or newer still applies.
        var next = newer
        next.name = "Newer still"
        next.rev = (newer.rev ?? 0) + 1
        h.store.apply(Changes(rev: next.rev ?? 0, garments: [next]))
        #expect(h.store.garment("g1")?.name == "Newer still")
        await h.stop()
    }
}
