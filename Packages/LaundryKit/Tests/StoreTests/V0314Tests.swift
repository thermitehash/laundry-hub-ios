import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.14 (app 1.5): "Done, I set it" (`dry_set_by_hand`), the
/// Clean (to put away) count in `data` (`clean_counts`), and Resume as a remote start.
@Suite("Server 0.3.14", .serialized)
@MainActor
struct V0314Tests {
    static let caps = WasherParityTests.caps0313 + ["dry_set_by_hand", "clean_counts"]

    static func server(_ version: String = "0.3.14", caps: [String] = caps) async -> FakeHAServer {
        await WasherParityTests.server(version, caps: caps)
    }

    @Test func capabilitiesGateTheNewFeatures() {
        let old = Permissions(role: .admin, owner: nil, capabilities: WasherParityTests.caps0313, wardrobeEnabled: true)
        #expect(!old.hasDrySetByHand && !old.hasCleanCounts)
        let new = Permissions(role: .admin, owner: nil, capabilities: Self.caps, wardrobeEnabled: true)
        #expect(new.hasDrySetByHand && new.hasCleanCounts)
        #expect(Capability.minimumVersion(Capability.drySetByHand) == "0.3.14")
        #expect(Policy.of("load/dry_set") == .tap, "members can say they set it too")
        #expect(Compatibility.knownErrorCodes.isSuperset(of: ["nothing_to_set", "invalid_role_entity", "remote_start_admin"]))
    }

    @Test func decodesTheNewFields() throws {
        let dry = try JSONValue.parse(Data(#"{"by_hand":true,"hand_text":"Set drying","hand_done":true}"#.utf8)).decode(LoadDry.self)
        #expect(dry.handDone == true && !dry.needsHandSetting)
        let open = try JSONValue.parse(Data(#"{"by_hand":true,"hand_text":"Set drying"}"#.utf8)).decode(LoadDry.self)
        #expect(open.needsHandSetting)
        let meta = try JSONValue.parse(Data(#"{"clean_to_put_away":{"total":3,"by_person":{"person.sam":2}}}"#.utf8))
            .decode(SnapshotMeta.self)
        #expect(meta.cleanCounts == CleanCounts(total: 3, byPerson: ["person.sam": 2]))
        // An older server's data has no field.
        #expect(try JSONValue.parse(Data("{}".utf8)).decode(SnapshotMeta.self).cleanCounts == nil)
    }

    // MARK: Done, I set it

    @Test func doneISetItHidesTheBanner() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.loadStart("darks"))
        try await h.until("load") { h.store.meta.load?.dry.needsHandSetting == true }
        _ = try await h.engine.call(.loadDrySet)
        try await h.until("set") { h.store.meta.load?.dry.handDone == true }
        #expect(h.store.meta.load?.dry.needsHandSetting == false)
        _ = try await h.engine.call(.loadCancel)
        await h.stop()
    }

    @Test func doneISetItIsRefusedWithNothingToSet() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        // No load (laundry.py refuses "not load or not by_hand" alike).
        do {
            _ = try await h.engine.call(.loadDrySet)
            Issue.record("expected nothing_to_set")
        } catch { #expect(WasherParityTests.code(error) == "nothing_to_set") }
        await h.stop()
    }

    // MARK: Resume is a remote start

    @Test func resumeOnlyWhileRemoteStartIsAllowed() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.loadStart("darks", confirmRemoteStart: true))
        _ = try await h.engine.call(.loadPause(resume: false))
        try await h.engine.fullRead()
        #expect(h.store.meta.load?.canResume == true && h.store.meta.washer?.canResume == true)
        await h.stop()
        // Members: can_resume is always false, and resuming is refused.
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.meta.load?.canResume == false && member.store.meta.washer?.canResume == false)
        #expect(member.store.meta.load?.canPause == false, "paused already")
        do {
            _ = try await member.engine.call(.loadPause(resume: true))
            Issue.record("expected remote_start_admin")
        } catch { #expect(WasherParityTests.code(error) == "remote_start_admin") }
        await member.stop()
        // Remote start off: nobody can resume.
        await server.setWasher { $0.remoteStart = false }
        let admin = try await Harness(server: server)
        try await admin.start()
        #expect(admin.store.meta.load?.canResume == false)
        await admin.stop()
    }

    // MARK: Clean (to put away) count

    @Test func cleanCountComesFromDataThenTheSensorThenLocally() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.loadStart("darks"))
        _ = try await h.engine.call(.loadDone("all"))
        try await h.engine.fullRead()
        #expect(h.store.meta.cleanCounts == CleanCounts(total: 2, byPerson: ["person.sam": 1, "person.alex": 1]))
        #expect(h.store.cleanToPutAwayCount == 2)
        await h.stop()
        // A member's total is only their own.
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.meta.cleanCounts == CleanCounts(total: 1, byPerson: ["person.alex": 1]))
        #expect(member.store.cleanToPutAwayCount == 1)
        await member.stop()
    }

    @Test func dataCountIsUsedOnlyWhileItIsCurrent() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let store = h.store
        // The server says 7 (garments this device can't see); the device has none clean.
        var meta = store.meta
        meta.cleanCounts = CleanCounts(total: 7)
        store.replaceAll(with: Snapshot(rev: store.rev ?? 0, garments: store.garments, washBins: store.washBins,
                                        dryTypes: store.dryTypes, unknownTags: [], meta: meta))
        #expect(store.cleanToPutAwayCount == 7)
        // A garment becomes clean through `changes`: the data field is stale now.
        var g = try #require(store.garments.first)
        g.state = GarmentState.putAway.rawValue
        g.location = Station.laundry
        g.rev = (g.rev ?? 0) + 1
        store.apply(Changes(rev: (store.rev ?? 0) + 1, garments: [g]))
        store.setCleanSensor(nil)
        #expect(store.cleanToPutAwayCount == 1, "falls back to the local count")
        store.setCleanSensor(CleanSensorReading(count: 8))
        #expect(store.cleanToPutAwayCount == 8, "then the sensor, when there is one")
        await h.stop()
    }

    @Test func olderServersKeepTheSensor() async throws {
        let server = await Self.server("0.3.13", caps: WasherParityTests.caps0313)
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.loadStart("darks"))
        _ = try await h.engine.call(.loadDone("all"))
        try await h.until("sensor read") { h.store.cleanSensor?.count == 2 }
        #expect(h.store.meta.cleanCounts == nil && h.store.cleanToPutAwayCount == 2)
        await h.stop()
    }
}
