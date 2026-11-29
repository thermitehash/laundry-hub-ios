import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Item 6: garments without a tag, tag attach/move/replace/remove, and "Wore it" (server v0.2.8).
@Suite("Untagged garments and wears (v0.2.8)", .serialized)
@MainActor
struct UntaggedTests {
    static func server(clock: @escaping @Sendable () -> Date = { .now }) async -> FakeHAServer {
        let server = await Harness.smallServer(clock: clock)
        await server.setCapabilities(["changes", "if_rev", "phone_tap", "member_enroll", "untagged_garments", "wear_log"])
        await server.setIntegrationVersion("0.2.8")
        return server
    }

    func createUntagged(_ h: Harness, name: String = "Wool scarf", owner: String? = "person.alex") async throws -> Garment {
        h.engine.perform(.createGarment(uid: nil, name: name, washBin: "darks", dryType: "hang", owner: owner,
                                        notes: nil, location: nil).adding("local_id", .string("local-\(name)")),
                         label: "adding \(name)")
        try await h.until("created \(name)") { h.store.outboxCount == 0 && h.store.garments.contains { $0.name == name && !$0.id.hasPrefix("local-") } }
        return try #require(h.store.garments.first { $0.name == name })
    }

    @Test func createUntaggedGarment() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let scarf = try await createUntagged(h)
        #expect(!scarf.isTagged && scarf.uids.isEmpty)
        #expect(scarf.locationKey == .clean)
        #expect(!scarf.missing)
        let sent = await h.server.commandLog.first { $0.name == "garment/create" }
        #expect(sent?.params["uid"] == nil && sent?.params["location"] == nil, "no tag means no location")
        await h.stop()
    }

    @Test func attachMoveReplaceAndRemoveTags() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let scarf = try await createUntagged(h)

        // Attach a given tag.
        _ = try await h.engine.call(.attachTag(scarf.id, uid: "AA11BB22"))
        try await h.until("attached") { h.store.garment(scarf.id)?.uids == ["AA11BB22"] }

        // A tag on another garment needs an explicit move.
        await #expect(throws: HAError.self) { try await h.engine.call(.attachTag(scarf.id, uid: "04A1B2C3D4E5F6")) }
        h.engine.perform(.attachTag(scarf.id, uid: "04A1B2C3D4E5F6", move: true), label: "moving the tag")
        do {
            try await h.until("moved") {
                h.store.garment(scarf.id)?.uids.contains("04A1B2C3D4E5F6") == true && h.store.outboxCount == 0
            }
        } catch {
            // Flaky in CI only: say where it stuck.
            let local = h.store.garment(scarf.id)
            let remote = await h.server.garments[scarf.id]
            let log = await h.server.commandLog.suffix(8).map { "\($0.name) \($0.params)" }
            Issue.record("""
                moved: local uids \(local?.uids ?? []) rev \(local?.rev ?? -1); server uids \(remote?.uids ?? []) \
                rev \(remote?.rev ?? -1); outbox \(h.store.outbox.map { "\($0.label) attempts \($0.attempts)" }); \
                banners \(h.store.banners.map(\.message)); connected \(h.engine.isConnected); log \(log)
                """)
            throw error
        }
        try await h.until("cardigan lost it") { h.store.garment("g1")?.isTagged == false }

        // Replace: wait for the next unknown tap, which replaces the scarf's tags.
        let wait = try await h.engine.call(.attachTag(scarf.id, replace: true))
        #expect(wait["linked"]?.boolValue == false && wait["waiting_until"] != nil)
        await h.server.stationTap(uid: "CC33DD44", station: "laundry")
        try await h.until("replaced") { h.store.garment(scarf.id)?.uids == ["CC33DD44"] }

        // Remove every tag: back to untagged.
        h.engine.perform(.removeTag(scarf.id), label: "removing the tag")
        try await h.until("removed") { h.store.garment(scarf.id)?.isTagged == false && h.store.outboxCount == 0 }
        await h.stop()
    }

    @Test func woreItWithUndoOnlineAndOffline() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let receipt = await h.engine.wear("g1")
        guard case .server = receipt else { Issue.record("online wear should come back with an id"); return }
        try await h.until("worn") { h.store.garment("g1")?.wearCount == 1 && h.store.garment("g1")?.lastWorn != nil }
        h.engine.undoWear(receipt)
        try await h.until("undone") { h.store.garment("g1")?.wearCount == 0 && h.store.outboxCount == 0 }
        #expect(await h.server.wears["g1"]?.isEmpty ?? true)

        // Offline: queued, shown at once, and Undo just drops it.
        await h.engine.suspend()
        let queued = await h.engine.wear("g1")
        guard case .queued = queued else { Issue.record("offline wear should be queued"); return }
        #expect(h.store.garment("g1")?.wearCount == 1, "applied locally while queued")
        h.engine.undoWear(queued)
        #expect(h.store.outboxCount == 0 && h.store.garment("g1")?.wearCount == 0)
        await h.stop()
    }

    @Test func unknownPhoneScanLinksToAnUntaggedGarment() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let scarf = try await createUntagged(h)

        let outcome = await h.engine.tap(uid: "EE55FF66")
        #expect(!outcome.isKnown)
        let candidates = try await h.engine.call(.linkCandidates(uid: "EE55FF66"))
        let ids = candidates["garments"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? []
        #expect(ids.first == scarf.id, "untagged garments are the candidates")
        h.engine.perform(.attachTag(scarf.id, uid: "EE55FF66"), label: "linking the tag")
        try await h.until("linked") { h.store.garment(scarf.id)?.uids == ["EE55FF66"] && h.store.outboxCount == 0 }

        // "Attach tag" then a phone tap completes the link.
        let hat = try await createUntagged(h, name: "Sun hat")
        _ = try await h.engine.call(.attachTag(hat.id))
        let linked = await h.engine.tap(uid: "1A2B3C4D")
        #expect(linked.linked && linked.garment?.id == hat.id)
        try await h.until("hat tagged") { h.store.garment(hat.id)?.uids == ["1A2B3C4D"] }
        await h.stop()
    }

    @Test func membersManageTheirOwnGarments() async throws {
        let server = await Self.server()
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        let permissions = member.store.permissions
        #expect(permissions.canCreateUntagged && permissions.canUseAddFlow)
        // Owner is forced to their own person.
        let mittens = try await createUntagged(member, name: "Mittens", owner: nil)
        #expect(mittens.owner == "person.alex")
        #expect(permissions.canWear(mittens) && permissions.canManageTags(mittens))
        _ = await member.engine.wear(mittens.id)
        try await member.until("member wore it") { member.store.garment(mittens.id)?.wearCount == 1 }
        // The tag they just tapped can go on their own garment.
        _ = await member.engine.tap(uid: "77889900")
        _ = try await member.engine.call(.attachTag(mittens.id, uid: "77889900"))
        try await member.until("member attached") { member.store.garment(mittens.id)?.uids == ["77889900"] }
        // Someone else's garment is refused, in the app and on the server.
        let other = Garment(id: "g2", uids: ["99AABBCC"], name: "Grey hoodie", owner: "person.sam", washBin: "darks", dryType: "hang")
        #expect(!permissions.canWear(other))
        await #expect(throws: HAError.self) { try await member.engine.call(.wear("g2")) }
        await member.stop()
    }

    /// Released v0.2.8: only an unknown tag links; a known tag's tap does its normal action;
    /// one session at a time (a new one replaces the old); 2 minutes.
    @Test func attachSessionRules() async throws {
        final class Clock: @unchecked Sendable { var now = Date() }
        let clock = Clock()
        let h = try await Harness(server: await Self.server(clock: { clock.now }))
        try await h.start()
        let scarf = try await createUntagged(h)
        let hat = try await createUntagged(h, name: "Sun hat")

        // A known tag during a session: its normal answer, nothing linked.
        _ = try await h.engine.call(.attachTag(scarf.id))
        let known = await h.engine.tap(uid: "04A1B2C3D4E5F6")
        #expect(!known.linked && known.garment?.id == "g1" && !known.actions.isEmpty)
        #expect(h.store.garment(scarf.id)?.isTagged == false)
        #expect(h.store.garment("g1")?.uids == ["04A1B2C3D4E5F6"], "a known tag never moves")

        // One session at a time: starting the hat's replaces the scarf's.
        _ = try await h.engine.call(.attachTag(hat.id))
        let linked = await h.engine.tap(uid: "5A5A5A5A")
        #expect(linked.linked && linked.garment?.id == hat.id)
        try await h.until("hat linked") { h.store.garment(hat.id)?.uids == ["5A5A5A5A"] }
        #expect(h.store.garment(scarf.id)?.isTagged == false)

        // Two minutes: after that an unknown tap is just unknown.
        _ = try await h.engine.call(.attachTag(scarf.id))
        clock.now = clock.now.addingTimeInterval(121)
        let late = await h.engine.tap(uid: "6B6B6B6B")
        #expect(!late.linked && !late.isKnown)
        #expect(h.store.garment(scarf.id)?.isTagged == false)
        await h.stop()
    }

    /// `{id, at, source}` now, `{source: "station", station}` in v0.3, and anything newer.
    @Test func wearEntriesDecodeAnySource() throws {
        let manual = try JSONDecoder.laundry.decode(WearEntry.self, from: Data(#"{"id":"01JD","at":"2026-11-29T08:10:00+00:00","source":"manual"}"#.utf8))
        #expect(manual.isUndoable && manual.station == nil)
        let station = try JSONDecoder.laundry.decode(WearEntry.self, from: Data(#"{"id":"01JE","at":"2026-11-29T09:00:00+00:00","source":"station","station":"closet_1"}"#.utf8))
        #expect(station.source == "station" && station.station == "closet_1" && !station.isUndoable)
        let future = try JSONDecoder.laundry.decode(WearEntry.self, from: Data(#"{"id":"01JF","source":"watch","confidence":0.8,"extra":{"a":1}}"#.utf8))
        #expect(future.source == "watch" && future.at == nil && !future.isUndoable)
        let bare = try JSONDecoder.laundry.decode(WearEntry.self, from: Data(#"{"id":"01JG"}"#.utf8))
        #expect(bare.source == "manual")
        let result = try JSONDecoder.laundry.decode([String: WearEntry].self, from: Data(#"{"wear":{"id":"w1","at":null,"source":"station","station":null}}"#.utf8))
        #expect(result["wear"]?.id == "w1")
    }

    @Test func featuresHiddenWithoutTheCapability() {
        let old = Permissions(role: .admin, owner: nil, capabilities: ["changes", "if_rev", "phone_tap"], wardrobeEnabled: true)
        let g = Garment(id: "g1", uids: ["04"], name: "x", washBin: "a", dryType: "b")
        #expect(!old.hasUntagged && !old.canWear(g) && !old.canManageTags(g))
        // Each capability gates only its own features.
        let wearOnly = Permissions(role: .admin, owner: nil, capabilities: ["changes", "if_rev", "wear_log"], wardrobeEnabled: true)
        #expect(wearOnly.canWear(g) && !wearOnly.hasUntagged && !wearOnly.canManageTags(g) && !wearOnly.canCreateUntagged)
        let untaggedOnly = Permissions(role: .admin, owner: nil, capabilities: ["changes", "if_rev", "untagged_garments"], wardrobeEnabled: true)
        #expect(!untaggedOnly.canWear(g) && untaggedOnly.canManageTags(g) && untaggedOnly.canCreateUntagged)
        let member = Permissions(role: .member, owner: "person.alex", capabilities: ["changes", "if_rev"], wardrobeEnabled: true)
        #expect(!member.canUseAddFlow)
        #expect(Compatibility.versionAdding(Capability.untaggedGarments) == "0.2.8")
        #expect(Compatibility.versionAdding(Capability.wearLog) == "0.2.8")
    }

    @Test func nullUIDNeverCrashes() throws {
        for json in [#"{"id":"g9","name":"Scarf","uids":null,"uid":null,"wash_bin":"a","dry_type":"b","state":"put_away","location":null}"#,
                     #"{"id":"g9","name":"Scarf","wash_bin":"a","dry_type":"b"}"#,
                     #"{"id":"g9","name":"Scarf","uids":[],"tagged":false,"wear_count":3,"last_worn":"2026-11-29T08:10:00+00:00"}"#] {
            let g = try JSONDecoder.laundry.decode(Garment.self, from: Data(json.utf8))
            #expect(g.id == "g9" && !g.isTagged)
        }
        let single = try JSONDecoder.laundry.decode(Garment.self, from: Data(#"{"id":"g8","name":"x","uid":"04AA"}"#.utf8))
        #expect(single.uids == ["04AA"])
        let tap = try JSONDecoder.laundry.decode(TapResult.self, from: Data(#"{"known":true,"linked":true,"uid":null,"garment":{"id":"g9","name":"Scarf","uids":[]}}"#.utf8))
        #expect(tap.linked && tap.garment?.id == "g9")
        #expect(Garment(id: "g9", uids: [], name: "x", washBin: "a", dryType: "b", state: "put_away").locationKey == .clean)
    }
}

extension LaundryCommand {
    func adding(_ key: String, _ value: JSONValue) -> LaundryCommand {
        var copy = self
        copy.params[key] = value
        return copy
    }
}
