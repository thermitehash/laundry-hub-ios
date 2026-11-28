import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

@MainActor
@Suite("Sync engine", .serialized)
struct SyncEngineTests {
    @Test func firstLaunchReadsEverything() async throws {
        let h = try await Harness()
        try await h.start()
        #expect(h.store.garments.map(\.name) == ["Grey hoodie", "Navy cardigan"])
        #expect(h.store.washBins.map(\.name) == ["Darks"])
        #expect(h.store.unknownTags.map(\.uid) == ["11223344"])
        #expect(h.store.rev == (await h.server.rev))
        #expect(h.store.apiInfo?.role == .admin)
        #expect((await h.server.commandLog).map(\.name).prefix(2) == ["api_info", "data"])
        await h.stop()
    }

    @Test func liveChangesArriveThroughSubscribe() async throws {
        let h = try await Harness()
        try await h.start()
        await h.server.externalEdit("g1") { $0.name = "Navy cardigan (panel)" }
        try await h.until("panel edit") { h.store.garment("g1")?.name == "Navy cardigan (panel)" }
        #expect(h.store.rev == (await h.server.rev))
        #expect((await h.server.commandLog).contains { $0.name == "changes" })
        await h.stop()
    }

    @Test func tombstonesDeleteRecords() async throws {
        let h = try await Harness()
        try await h.start()
        await h.server.externalDelete("g2")
        try await h.until("tombstone") { h.store.garment("g2") == nil }
        await h.stop()
    }

    @Test func resetFallsBackToFullRead() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        await h.server.externalEdit("g1") { $0.name = "Renamed while away" }
        await h.server.setMinimumRev((await h.server.rev))  // tombstone window passed
        await h.server.clearLog()
        try await h.start()
        try await h.until("renamed") { h.store.garment("g1")?.name == "Renamed while away" }
        let names = await h.server.commandLog.map(\.name)
        #expect(names.contains("changes") && names.contains("data"))
        await h.stop()
    }

    @Test func offlineEditsApplyLocallyAndSendInOrder() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        h.engine.perform(.updateGarment("g1", ["name": "One"]), label: "your edit to Navy cardigan")
        h.engine.perform(.updateGarment("g1", ["notes": "Two"]), label: "your edit to Navy cardigan")
        h.engine.perform(.setLocation("g2", .inWash), label: "moving Grey hoodie")
        #expect(h.store.garment("g1")?.name == "One")
        #expect(h.store.garment("g1")?.notes == "Two")
        #expect(h.store.garment("g2")?.state == "in_wash")
        #expect(h.store.outboxCount == 3)
        await h.server.clearLog()
        try await h.start()
        try await h.until("outbox flushed") { h.store.outboxCount == 0 }
        #expect(await h.mutations() == ["garment/update", "garment/update", "garment/set_location"])
        // The second edit was rebased onto the first one's new rev: no self-conflict.
        #expect(h.store.banners.isEmpty)
        #expect(await h.server.garments["g1"]?.notes == "Two")
        #expect(await h.server.garments["g1"]?.name == "One")
        // Every write carried if_rev.
        #expect(await h.server.commandLog.filter { $0.name == "garment/update" }.allSatisfy { $0.ifRev != nil })
        await h.stop()
    }

    @Test func conflictKeepsServerVersionAndOffersReapply() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        h.engine.perform(.updateGarment("g1", ["name": "Mine"]), label: "your edit to Navy cardigan")
        await h.server.externalEdit("g1") { $0.name = "Theirs" }
        try await h.start()
        try await h.until("conflict banner") { !h.store.banners.isEmpty && h.store.outboxCount == 0 }
        #expect(h.store.garment("g1")?.name == "Theirs")
        let banner = try #require(h.store.banners.first)
        #expect(banner.message == "Changed on Home Assistant — your edit to Navy cardigan wasn't applied")
        guard case .conflict = banner.kind else { Issue.record("not a conflict banner"); return }

        h.engine.reapply(banner)
        try await h.until("re-applied") { h.store.outboxCount == 0 && h.store.garment("g1")?.name == "Mine" }
        #expect(await h.server.garments["g1"]?.name == "Mine")
        #expect(h.store.banners.isEmpty)
        await h.stop()
    }

    @Test func staleTapsExpire() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        h.engine.applyTap(uid: "04A1B2C3D4E5F6", action: TapAction(id: "in_wash:darks"))
        #expect(h.store.garment("g1")?.state == "in_wash", "applied locally right away")
        h.clock = h.clock.addingTimeInterval(11 * 60)
        await h.server.clearLog()
        try await h.start()
        try await h.until("expired") { h.store.outboxCount == 0 && !h.store.banners.isEmpty }
        #expect(await h.mutations().isEmpty, "a stale tap must not move the garment")
        #expect(h.store.garment("g1")?.state == "put_away", "local effect reverted to the server's version")
        if case .expiredTaps = h.store.banners.first?.kind {} else { Issue.record("expected expired banner") }
        await h.stop()
    }

    @Test func freshTapsAreSent() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        h.engine.applyTap(uid: "04A1B2C3D4E5F6", action: TapAction(id: "in_wash:darks"))
        h.clock = h.clock.addingTimeInterval(9 * 60)
        try await h.start()
        try await h.until("tap sent") { h.store.outboxCount == 0 }
        let garment = try #require(await h.server.garments["g1"])
        #expect(garment.state == "in_wash")
        #expect(garment.recentTaps.last?.station == "phone:Test")
        await h.stop()
    }

    @Test func onlineTapLooksUpAndOfflineUsesCache() async throws {
        let h = try await Harness()
        try await h.start()
        let known = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(known.garment?.id == "g1")
        #expect(!known.offline)
        #expect(known.actions.map(\.id) == ["put_away:closet_2", "in_wash:darks", "drying:hang"])
        let unknown = await h.engine.tap(uid: "DEADBEEF")
        #expect(!unknown.isKnown)
        try await h.until("unknown tag recorded") { h.store.unknownTags.contains { $0.uid == "DEADBEEF" } }
        await h.stop()
        let offline = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(offline.offline && offline.garment?.id == "g1")
        #expect(offline.actions.count == 4)
    }

    @Test func garmentCreatedOfflineGetsItsRealID() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        var create = LaundryCommand.createGarment(uid: "11223344", name: "New scarf", washBin: "darks", dryType: "hang",
                                                  owner: nil, notes: nil, location: "closet_2")
        create.params["local_id"] = "local-1"
        h.engine.perform(create, label: "adding New scarf")
        h.engine.perform(.updateGarment("local-1", ["notes": "Gift"]), label: "your edit to New scarf")
        #expect(h.store.garment("local-1")?.state == "put_away")
        #expect(h.store.unknownTags.isEmpty, "the tag is no longer unknown")
        try await h.start()
        try await h.until("created") { h.store.outboxCount == 0 }
        let created = try #require(await h.server.garments.values.first { $0.name == "New scarf" })
        #expect(created.notes == "Gift")
        #expect(h.store.garment("local-1") == nil)
        #expect(h.store.garment(created.id) != nil)
        #expect(await h.server.commandLog.first { $0.name == "garment/create" }?.params["local_id"] == nil)
        await h.stop()
    }

    @Test func serverRefusalDropsTheEditWithAMessage() async throws {
        let h = try await Harness()
        try await h.start()
        h.engine.perform(.updateGarment("g1", ["remove_uid": "04A1B2C3D4E5F6"]), label: "your edit to Navy cardigan")
        try await h.until("refused") { h.store.outboxCount == 0 && !h.store.banners.isEmpty }
        #expect(h.store.banners.first?.message.contains("only tag") == true)
        #expect(h.store.garment("g1")?.uids == ["04A1B2C3D4E5F6"])
        await h.stop()
    }

    @Test func bulkCommandsSendIfRevs() async throws {
        let h = try await Harness()
        try await h.start()
        h.engine.perform(.reassign(field: "dry_type", to: "hang", garmentIDs: ["g1", "g2"]), label: "moving 2 garments")
        try await h.until("sent") { h.store.outboxCount == 0 }
        let sent = try #require(await h.server.commandLog.first { $0.name == "reassign" })
        #expect(sent.params["if_revs"]?.objectValue?.keys.sorted() == ["g1", "g2"])
        await h.stop()
    }

    @Test func photosUploadFromTheOutbox() async throws {
        let h = try await Harness()
        try await h.start()
        await h.stop()
        let jpeg = try #require(DemoData.swatch(colors: ["navy"], pattern: "solid", seed: 1))
        let file = try h.photos.save(jpeg)
        h.store.enqueue(LaundryCommand("photo/upload", ["garment_id": "g1"]), label: "the photo of Navy cardigan", kind: .photo, photoFile: file)
        #expect(h.store.garment("g1")?.photos.first == "local-\(file)", "shown before upload")
        try await h.start()
        try await h.until("uploaded") { h.store.outboxCount == 0 }
        #expect(await h.server.garments["g1"]?.photos.count == 1)
        #expect(h.store.garment("g1")?.photos.first?.hasPrefix("local-") == false)
        #expect(h.photos.data(file) == nil, "local file removed after upload")
        await h.stop()
    }

    @Test func memberSeesOnlyOwnGarments() async throws {
        let h = try await Harness(token: "member-token")
        try await h.start()
        #expect(h.store.garments.map(\.id) == ["g1"])
        #expect(h.store.permissions.isAdmin == false)
        #expect(h.store.unknownTags.isEmpty)
        // A garment handed to the member appears; one taken away disappears.
        await h.server.externalEdit("g2") { $0.owner = "person.alex" }
        try await h.until("given") { h.store.garment("g2") != nil }
        await h.server.externalEdit("g1") { $0.owner = "person.sam" }
        try await h.until("taken") { h.store.garment("g1") == nil }
        await h.stop()
    }

    @Test func cacheSurvivesRestartAndOutboxReplays() async throws {
        let container = try CacheSchema.container(appGroup: nil, inMemory: true)
        let first = LaundryStore(container: container)
        let snapshot = Snapshot(rev: 5, garments: [Garment(id: "g1", uids: ["04A1B2C3"], name: "A", washBin: "b", dryType: "d", rev: 5)],
                                washBins: [], dryTypes: [], unknownTags: [], meta: SnapshotMeta())
        first.replaceAll(with: snapshot)
        first.enqueue(.updateGarment("g1", ["name": "B"]), label: "edit")
        let second = LaundryStore(container: container)
        #expect(second.rev == 5)
        #expect(second.garment("g1")?.name == "B")
        #expect(second.outbox.first?.ifRev == 5)
        second.removeOutbox(try #require(second.outbox.first))
        #expect(second.garment("g1")?.name == "A", "dropping the write reverts to server truth")
        second.wipe()
        #expect(second.garments.isEmpty && second.rev == nil && second.outboxCount == 0)
    }
}
