import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.10–v0.3.13 (app 1.4): Undo that takes the learned rule back,
/// remote start for confirming admins only, Find washer best/others, the power
/// sensor picker, the roles summary and drying set by hand. Each is gated on its
/// capability (or, for 0.3.13's fields, on the field being there).
@Suite("Washer parity (0.3.10–0.3.13)", .serialized)
@MainActor
struct WasherParityTests {
    static let caps0313 = CareLaundryTests.caps039 + ["assign_unowned", "calibrate_drying", "care_undo", "remote_start_admin",
                                                      "power_candidates"]

    static func server(_ version: String = "0.3.13", caps: [String] = caps0313) async -> FakeHAServer {
        let server = await CareLaundryTests.server(caps: caps)
        await server.setIntegrationVersion(version)
        return server
    }

    static func code(_ error: any Error) -> String? {
        if case .server(let code, _, _)? = error as? HAError { return code }
        return nil
    }

    // MARK: Gating

    @Test func capabilitiesGateTheNewWasherFeatures() {
        let old = Permissions(role: .admin, owner: nil, capabilities: CareLaundryTests.caps039, wardrobeEnabled: true)
        #expect(!old.hasCareUndo && !old.hasRemoteStartAdmin && !old.hasPowerCandidates)
        let new = Permissions(role: .admin, owner: nil, capabilities: Self.caps0313, wardrobeEnabled: true)
        #expect(new.hasCareUndo && new.hasRemoteStartAdmin && new.hasPowerCandidates)
        #expect(Capability.minimumVersion(Capability.careUndo) == "0.3.11")
        #expect(Capability.minimumVersion(Capability.powerCandidates) == "0.3.12")
        let member = Permissions(role: .member, owner: "person.alex", capabilities: Self.caps0313, wardrobeEnabled: true)
        #expect(Policy.of("care/undo_learned") == .own, "members: their own garments")
        #expect(!member.allows(.washerPowerCandidates), "admin only")
    }

    // MARK: Undo learned (0.3.11)

    @Test func undoLearnedPutsTheBinBackAndRemovesTheRule() async throws {
        let server = await Self.server()
        await server.markCareToConfirm("g5", washBin: "darks", dryType: "dryer", confidence: 0.6)
        let h = try await Harness(server: server)
        var answered: (Garment, String?)?
        h.engine.onCareAnswer = { garment, eventID in answered = (garment, eventID) }
        try await h.start()
        h.engine.applyTap(uid: "04AA", action: TapAction(id: "in_wash:reds"))
        try await h.until("answered") { answered != nil && h.store.outboxCount == 0 }
        let eventID = try #require(answered?.1, "the tap result carries event_id")
        #expect(h.store.garment("g5")?.v3.careSuggestion?.learned?.eventID == eventID)
        let learned = try await h.engine.call(.careRules)["rules"]?.arrayValue ?? []
        #expect(learned.count == 1, "the tap taught a rule")
        // Wrong event: refused.
        do {
            _ = try await h.engine.call(.careUndoLearned("g5", eventID: "nope"))
            Issue.record("expected unknown_event")
        } catch { #expect(Self.code(error) == "unknown_event") }
        let result = try await h.engine.call(.careUndoLearned("g5", eventID: eventID))
        #expect(result["undone"]?.boolValue == true)
        let g = try #require(h.store.garment("g5"))
        #expect(g.washBin == "darks" && !g.v3.careDone.washBin && g.v3.careToConfirm)
        try await h.until("rule gone") { h.store.meta.careRules.isEmpty }
        await h.stop()
    }

    @Test func olderServersSendNoEventID() async throws {
        let server = await Self.server("0.3.9", caps: CareLaundryTests.caps039)
        await server.markCareToConfirm("g5", washBin: "darks", dryType: "dryer", confidence: 0.6)
        let h = try await Harness(server: server)
        var answered: (Garment, String?)?
        h.engine.onCareAnswer = { garment, eventID in answered = (garment, eventID) }
        try await h.start()
        h.engine.applyTap(uid: "04AA", action: TapAction(id: "in_wash:reds"))
        try await h.until("answered") { answered != nil }
        #expect(answered?.1 == nil && !h.store.permissions.hasCareUndo, "the app falls back to care/confirm")
        await h.stop()
    }

    // MARK: Remote start (0.3.11)

    @Test func remoteStartOnlyForAConfirmingAdmin() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.meta.washer?.remoteStartAllowed == true)
        // Without the confirmation the settings go on, but the machine isn't started.
        var load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(!load.applied.contains { $0.role == "start" } && !load.applied.isEmpty)
        _ = try await h.engine.call(.loadCancel)
        load = try #require(try await h.engine.call(.loadStart("darks", confirmRemoteStart: true))["load"]?.decode(Load.self))
        #expect(load.applied.last?.role == "start")
        _ = try await h.engine.call(.loadCancel)
        await h.stop()
        // Members: remote_start_allowed is always false, and confirming does nothing.
        await server.setMachineStatus(WasherStatus(running: false, phase: "idle"), remoteControl: true)
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.meta.washer?.remoteStartAllowed == false)
        let mine = try #require(try await member.engine.call(.loadStart("darks", confirmRemoteStart: true))["load"]?.decode(Load.self))
        #expect(!mine.applied.contains { $0.role == "start" })
        await member.stop()
    }

    // MARK: Find washer, power sensors, roles (0.3.12 / 0.3.13)

    @Test func findWasherListsTheBestMatchThenOthers() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        let search = try await h.engine.call(.washerDevices).decode(WasherSearch.self)
        #expect(search.devices.map(\.id) == ["dev_samsung"] && search.devices.first?.best == true)
        #expect(search.devices.first?.searchLine == "Samsung SmartThings · 13 of 19 roles · washer-dryer")
        #expect(search.others.map(\.id) == ["dev_tv", "dev_dishwasher"] && search.reason == nil)
        await server.setWasherDevices([])
        let none = try await h.engine.call(.washerDevices).decode(WasherSearch.self)
        #expect(none.isEmpty && none.reason?.hasPrefix("No device in Home Assistant looks like a washer") == true)
        await h.stop()
        // 0.3.8: a plain device list still decodes.
        let old = try JSONValue.parse(Data(#"{"devices":[{"id":"d1","name":"Washer"}]}"#.utf8)).decode(WasherSearch.self)
        #expect(old.devices.map(\.id) == ["d1"] && old.others.isEmpty && !old.devices[0].best)
    }

    @Test func powerSensorPickerIsSpanFirstAndValidated() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["power"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        let sensors = try await h.engine.call(.washerPowerCandidates)["sensors"]?.decode([PowerCandidate].self) ?? []
        #expect(sensors.first?.isSpan == true && sensors.first?.label == "Laundry circuit · 3.2 W")
        #expect(h.store.meta.washer?.powerCandidates.count == 3, "data.washer carries them in power mode")
        #expect(h.store.meta.washer?.powerQuietMinutes == 5 && h.store.meta.washer?.powerDryWatts == 700)
        do {
            _ = try await h.engine.call(.washerConfig(["power_entity": "sensor.made_up"]))
            Issue.record("expected invalid_power_sensor")
        } catch { #expect(Self.code(error) == "invalid_power_sensor") }
        _ = try await h.engine.call(.washerConfig(["power_entity": .null]))
        #expect(h.store.meta.washer?.powerEntity == nil, "None clears it")
        await h.stop()
    }

    @Test func linkedWasherCarriesTheRolesSummary() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.washerConfig(["device_id": "dev_samsung", "mode": "device"]))
        let washer = try #require(h.store.meta.washer)
        #expect(washer.rolesSummary?.rolesText == "13 of 19 roles filled · 6 not available on this washer")
        #expect(washer.rolesLine == "13 of 19 roles filled · 1 calculated · 5 not available")
        #expect(washer.rolesSummary?.derived("time_remaining")?.text == "Calculated from Completion time")
        let detect = try await h.engine.call(.washerDetect("dev_samsung")).decode(WasherDetect.self)
        #expect(detect.rolesSummary?.rolesFilled == 13)
        // One entity per role.
        do {
            _ = try await h.engine.call(.washerConfig(["roles": .object(["spin": "select.washer_soil_level"])]))
            Issue.record("expected duplicate_role")
        } catch { #expect(Self.code(error) == "duplicate_role") }
        await h.stop()
    }

    // MARK: Drying by hand (0.3.13)

    @Test func dryingByHandOnTheSamsung() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        let plan = try await h.engine.call(.loadPlan("darks")).decode(LoadPlan.self)
        #expect(plan.machine.byHand && plan.machine.handText == "Set drying on the washer: Low · Less dry · 60 min")
        let load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(load.dry.byHand == true && load.dry.handText == plan.machine.handText)
        await h.stop()
        // 0.3.12 doesn't send it: the app keeps its own "Set the dryer by hand" line.
        await server.setIntegrationVersion("0.3.12")
        let old = try await Harness(server: server)
        try await old.start()
        let oldPlan = try await old.engine.call(.loadPlan("darks")).decode(LoadPlan.self)
        #expect(!oldPlan.machine.byHand, "0.3.12 sends no by_hand")
        await old.stop()
    }

    @Test func drySummariesJoinWithDots() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        #expect(h.store.dryTypes.first { $0.id == "low" }?.summary == "Low · Less dry · 40 min")
        await h.stop()
    }
}
