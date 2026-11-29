import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.7 (care suggestions) and v0.3.8 (washer settings, loads, the
/// washer link) end to end against the fake server, plus v0.3.9 (pause, the
/// offline fallback, the clean sensor and "Whose was this?").
@Suite("Care, settings, loads and the washer", .serialized)
@MainActor
struct CareLaundryTests {
    static let caps = V3Tests.v03 + ["purchases", "purchase_assign", "care_suggest", "care_fields", "wash_settings",
                                     "washer_link", "loads"]

    /// Darks / Reds / Delicates, and Dryer / Dryer low / Hang rod / Lay flat.
    static func server(caps: [String] = caps) async -> FakeHAServer {
        let server = FakeHAServer(meta: SnapshotMeta(wardrobe: WardrobeInfo(enabled: true), taxonomy: .standard,
                                                     purchases: PurchasesInfo(connected: true),
                                                     persons: [Person(entityID: "person.alex", name: "Alex"),
                                                               Person(entityID: "person.sam", name: "Sam")]))
        await server.addUser(.init(token: "member-token", role: .member, owner: "person.alex"))
        func g(_ id: String, _ name: String, owner: String, bin: String, dry: String, state: String = "in_wash", uid: String? = nil,
               color: String? = nil) -> Garment {
            var garment = Garment(id: id, uids: [uid ?? "04\(id)"], name: name, owner: owner, washBin: bin, dryType: dry,
                                  state: state, location: state == "in_wash" ? "laundry" : "closet_1")
            if let color {
                var d = GarmentDescription()
                d.colors = [NamedColor(name: color, hex: "#000000")]
                d.material = ["cotton"]
                d.type = "top"
                garment.description = d
            }
            return garment
        }
        await server.seed(
            zones: [Zone(id: "darks", type: ZoneType.washBin, name: "Darks", color: [40, 40, 160], order: 0),
                    Zone(id: "reds", type: ZoneType.washBin, name: "Reds", color: [255, 0, 0], order: 1),
                    Zone(id: "delicates", type: ZoneType.washBin, name: "Delicates", color: [255, 105, 180], order: 2),
                    Zone(id: "dryer", type: ZoneType.dryType, name: "Dryer", color: [255, 120, 0], order: 0),
                    Zone(id: "low", type: ZoneType.dryType, name: "Dryer low", color: [255, 200, 120], order: 1),
                    Zone(id: "hang", type: ZoneType.dryType, name: "Hang rod", color: [0, 200, 255], order: 2),
                    Zone(id: "flat", type: ZoneType.dryType, name: "Lay flat", color: [120, 255, 120], order: 3)],
            garments: [
                g("g1", "Grey hoodie", owner: "person.sam", bin: "darks", dry: "dryer"),
                g("g2", "Black leggings", owner: "person.alex", bin: "darks", dry: "low"),
                g("g3", "Dark jeans", owner: "person.alex", bin: "darks", dry: "hang"),
                g("g4", "Merino tee", owner: "person.sam", bin: "darks", dry: "flat"),
                g("g5", "Red tee", owner: "person.alex", bin: "darks", dry: "dryer", state: "put_away", uid: "04AA", color: "red"),
            ],
            cards: [
                PurchaseCard(id: "c1", store: "Northfold", storeKey: "northfold", currency: "USD", name: "Navy merino crew",
                             brand: "Northfold", color: "Navy", quantity: 1, unitPrice: 89),
                PurchaseCard(id: "c2", store: "Target", storeKey: "target", currency: "USD", name: "Plain crew socks",
                             color: "Grey", quantity: 1, unitPrice: 8, owner: "person.alex"),
            ]
        )
        await server.setCapabilities(caps)
        await server.setIntegrationVersion("0.3.8")
        return server
    }

    // MARK: Gating

    @Test func capabilitiesGateCareSettingsLoadsAndTheWasher() {
        let old = Permissions(role: .admin, owner: nil, capabilities: V3Tests.v03, wardrobeEnabled: true)
        #expect(!old.hasCareSuggest && !old.hasWashSettings && !old.hasLoads && !old.hasWasherLink && !old.canRunLoads)
        let new = Permissions(role: .admin, owner: nil, capabilities: Self.caps, wardrobeEnabled: true)
        #expect(new.hasCareSuggest && new.hasCareFields && new.canEditZoneSettings && new.canSetUpWasher && new.canRunLoads)
        #expect(!new.hasWasherPause, "0.3.9 isn't listed")
        let member = Permissions(role: .member, owner: "person.alex", capabilities: Self.caps, wardrobeEnabled: true)
        #expect(member.canRunLoads && !member.canEditZoneSettings && !member.canSetUpWasher && !member.canDeleteCareRules)
        #expect(Capability.minimumVersion(Capability.careSuggest) == "0.3.7")
        #expect(Capability.minimumVersion(Capability.loads) == "0.3.8")
        #expect(Capability.minimumVersion(Capability.washerPause) == "0.3.9")
    }

    // MARK: Care suggestions (0.3.7)

    @Test func newGarmentFromCardNeverNeedsABin() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        // Accept: sure suggestions are confirmed, the rest wait as "to confirm".
        let made = try await h.engine.call(.newGarmentFromCard("c1"))
        let sure = try made.decode(Garment.self)
        #expect(sure.washBin == "darks" && sure.v3.careSuggestion?.label == "Darks · Dryer")
        #expect(sure.v3.careStatus == "confirmed", "navy is a sure guess")
        try await h.until("card matched") { h.store.purchaseCard("c1")?.status == "matched" && h.store.garment(sure.id) != nil }
        // Decide later: always to confirm, shown with "(suggested)".
        let later = try await h.engine.call(.newGarmentFromCard("c2", care: .later)).decode(Garment.self)
        #expect(later.v3.careToConfirm && later.v3.careDone == .none)
        try await h.until("in the store") { h.store.careToConfirm.map(\.id) == [later.id] }
        await h.stop()
    }

    @Test func confirmingAppliesLocallyLearnsARuleAndConfirmsFieldsSeparately() async throws {
        let server = await Self.server()
        await server.markCareToConfirm("g5", washBin: "darks", dryType: "dryer", confidence: 0.6)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.garment("g5")?.v3.careToConfirm == true)
        // The wash bin alone (0.3.8 `fields`): still to confirm.
        h.engine.perform(.careConfirm("g5", washBin: "reds", fields: [.washBin]), label: "care")
        #expect(h.store.garment("g5")?.washBin == "reds" && h.store.garment("g5")?.v3.careDone.washBin == true,
                "applied at once, offline-safe")
        try await h.until("sent") { h.store.outboxCount == 0 }
        #expect(h.store.garment("g5")?.v3.careToConfirm == true && h.store.garment("g5")?.v3.careDone.dryType == false)
        let sent = await server.commandLog.last { $0.name == "care/confirm" }
        #expect(sent?.params["if_rev"] == nil, "confirming care never conflicts")
        #expect(sent?.params["fields"] == .array([.string("wash_bin")]))
        // The correction taught a rule; the list refreshes.
        try await h.until("rule listed") { h.store.meta.careRules.first?.text == "red cotton top → Reds" }
        // The dry type: confirmed.
        h.engine.perform(.careConfirm("g5", dryType: "hang", fields: [.dryType]), label: "care")
        try await h.until("confirmed") { h.store.outboxCount == 0 && h.store.garment("g5")?.v3.careToConfirm == false }
        #expect(h.store.garment("g5")?.dryType == "hang")
        await h.stop()
    }

    @Test func bulkAcceptsOnlyTheSureOnesAndRowsWithChips() async throws {
        let server = await Self.server()
        await server.markCareToConfirm("g1", confidence: 0.9)
        await server.markCareToConfirm("g4", confidence: 0.5)
        await server.markCareToConfirm("g3", confidence: 0.4)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.careToConfirm.count == 3)
        let result = try await h.engine.call(.careBulkConfirm(items: [("g3", nil, "flat")], acceptHigh: true))
            .decode(CareBulkResult.self)
        #expect(Set(result.done) == ["g1", "g3"] && result.rulesLearned == 1)
        #expect(result.toConfirm.map(\.id) == ["g4"])
        try await h.until("synced") { h.store.careToConfirm.map(\.id) == ["g4"] }
        #expect(h.store.garment("g3")?.dryType == "flat")
        await h.stop()
    }

    @Test func aPhoneTapIntoAnotherBinConfirmsOnlyTheWashBin() async throws {
        let server = await Self.server()
        await server.markCareToConfirm("g5", washBin: "darks", dryType: "dryer", confidence: 0.6)
        let h = try await Harness(server: server)
        try await h.start()
        let outcome = await h.engine.tap(uid: "04AA")
        let bins = outcome.actions.map(\.id).filter { $0.hasPrefix("in_wash:") }
        #expect(bins == ["in_wash:darks", "in_wash:reds", "in_wash:delicates"], "every bin is offered while care is suggested")
        h.engine.applyTap(uid: "04AA", action: TapAction(id: "in_wash:reds"))
        try await h.until("answered") { h.store.outboxCount == 0 && h.store.garment("g5")?.v3.careSuggestion?.undoBin == "darks" }
        let g = try #require(h.store.garment("g5"))
        #expect(g.washBin == "reds" && g.v3.careDone.washBin && !g.v3.careDone.dryType && g.v3.careToConfirm)
        // Undo puts the suggested bin back (care/confirm with the old bin, wash bin only).
        h.engine.perform(.careConfirm("g5", washBin: "darks", fields: [.washBin]), label: "undo")
        try await h.until("undone") { h.store.outboxCount == 0 && h.store.garment("g5")?.washBin == "darks" }
        await h.stop()
    }

    @Test func careRulesListAndAdminOnlyDelete() async throws {
        let server = await Self.server()
        await server.seedCareRule(FakeCareRule(id: "r1", key: .init(color: "red", material: "cotton", kind: "top"),
                                               washBin: "reds", dryType: "hang", uses: 2))
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        try await member.until("rules") { member.store.meta.careRules.map(\.text) == ["red cotton top → Reds · Hang rod"] }
        #expect(!member.store.permissions.canDeleteCareRules)
        await #expect(throws: HAError.self) { try await member.engine.call(.careRuleDelete("r1")) }
        await member.stop()
        let admin = try await Harness(server: server)
        try await admin.start()
        _ = try await admin.engine.call(.careRuleDelete("r1"))
        #expect(admin.store.meta.careRules.isEmpty)
        await #expect(throws: HAError.self) { try await admin.engine.call(.careRuleDelete("r1")) }
        await admin.stop()
    }

    // MARK: Settings (0.3.8)

    @Test func zonesCarryDefaultsAndEditsSendOnlyWhatChanged() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        let darks = try #require(h.store.zone("darks")?.washSettings)
        #expect(darks.spin == "medium" && darks.notes == "Inside out; wash with like colours", "defaults from the name")
        #expect(h.store.zone("darks")?.summary == "Normal · Cold · Medium spin · Detergent standard")
        #expect(h.store.zone("hang")?.drySettings?.method == "hang" && h.store.zone("low")?.drySettings?.heat == "low")
        var edited = darks
        edited.extraRinse = true
        edited.cycleMinutes = 70
        let changes = edited.changes(from: darks)
        #expect(Set(changes.keys) == ["extra_rinse", "cycle_minutes"])
        _ = try await h.engine.call(.zoneSettings("darks", changes))
        #expect(h.store.zone("darks")?.washSettings?.cycleMinutes == 70)
        #expect(h.store.zone("darks")?.summary?.hasSuffix("Extra rinse") == true)
        #expect(edited.changes(from: edited).isEmpty, "unchanged: nothing to save")
        await #expect(throws: HAError.self) { try await h.engine.call(.zoneSettings("darks", ["spin": .string("ludicrous")])) }
        await h.stop()
    }

    // MARK: Loads (0.3.8)

    @Test func thePlanSplitsByDryTypeWithTheGentlestHeat() async throws {
        let h = try await Harness(server: await Self.server())
        try await h.start()
        let plan = try await h.engine.call(.loadPlan("darks")).decode(LoadPlan.self)
        #expect(plan.count == 4 && plan.washSummary.hasPrefix("Normal · Cold"))
        #expect(plan.machine.text == "Dry in machine: 2 (Low, Less dry)")
        #expect(plan.machine.reason == "Low because of the Black leggings")
        #expect(plan.takeOut.text == "Take out before drying: 2 — hang 1, lay flat 1")
        #expect(plan.takeOut.groups.map(\.name).sorted() == ["Hang rod", "Lay flat"])
        await h.stop()
        // Members: counts stay household-wide, only their garments by name, no reason.
        let member = try await Harness(token: "member-token", server: h.server)
        try await member.start()
        let theirs = try await member.engine.call(.loadPlan("darks")).decode(LoadPlan.self)
        #expect(theirs.machine.count == 2 && theirs.machine.garments.map(\.name) == ["Black leggings"])
        #expect(theirs.machine.reason.isEmpty)
        #expect(theirs.takeOut.groups.flatMap(\.garments).map(\.name) == ["Dark jeans"])
        await member.stop()
    }

    @Test func aManualLoadRunsWashThenDryAndEndsClean() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        let start = try await h.engine.call(.loadStart("darks"))
        let load = try #require(try start["load"]?.decode(Load.self))
        #expect(load.mode == "manual" && load.phase == "washing" && load.modeLabel == "Timer")
        #expect(h.store.meta.load?.id == load.id, "the answer is stored for Home")
        // One load at a time.
        await #expect(throws: HAError.self) { try await h.engine.call(.loadStart("darks")) }
        // Wash done: the air-dry garments come out and dry.
        _ = try await h.engine.call(.loadDone("wash"))
        try await h.until("take out") { h.store.garment("g3")?.state == "drying" && h.store.garment("g4")?.state == "drying" }
        #expect(h.store.meta.load?.phase == "drying")
        #expect(h.store.meta.load?.takeOutText == "Dark jeans: hang; Merino tee: lay flat")
        // Load done: machine-dried garments are clean, at the laundry.
        _ = try await h.engine.call(.loadDone("all"))
        try await h.until("clean") { h.store.cleanToPutAway.map(\.id).sorted() == ["g1", "g2"] }
        #expect(h.store.garment("g3")?.state == "drying", "hung garments stay drying until tapped")
        #expect(h.store.meta.load?.phase == "done")
        _ = try await h.engine.call(.loadCancel)
        #expect(h.store.meta.load == nil)
        await #expect(throws: HAError.self) { try await h.engine.call(.loadStart("reds")) }  // empty_bin
        await h.stop()
    }

    @Test func membersSeeCountsButOnlyTheirOwnGarmentsInALoad() async throws {
        let server = await Self.server()
        let admin = try await Harness(server: server)
        try await admin.start()
        _ = try await admin.engine.call(.loadStart("darks"))
        await admin.stop()
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        let load = try #require(member.store.meta.load)
        #expect(load.machineTotal == 2 && load.machine.map(\.name) == ["Black leggings"])
        #expect(load.takeOutTotal == 2 && load.takeOut.map(\.name) == ["Dark jeans"] && load.takeOutText == nil)
        #expect(member.store.meta.washer?.roles.isEmpty == true, "members get mode, combo, status only")
        await member.stop()
    }

    // MARK: The washer link (0.3.8)

    @Test func linkingTheWasherFillsRolesAndAppliesSettingsAtStart() async throws {
        let server = await Self.server()
        let h = try await Harness(server: server)
        try await h.start()
        let devices = try await h.engine.call(.washerDevices)["devices"]?.decode([WasherDevice].self) ?? []
        #expect(devices.map(\.name) == ["Washer"])
        let found = try await h.engine.call(.washerDetect("dev_samsung")).decode(WasherDetect.self)
        #expect(found.profileName == "Samsung SmartThings" && found.roles["dry_heat"] == .some(nil))
        _ = try await h.engine.call(.washerConfig(["device_id": .string("dev_samsung"), "mode": .string("device")]))
        let washer = try #require(h.store.meta.washer)
        #expect(washer.isLinked && washer.entity(for: "spin") == "select.washer_spin_level")
        #expect(washer.dryIsInstruction, "no dryer heat or dryness entities: the dry choice is an instruction")
        #expect(washer.roleLabel("softener") == "Softener / bleach compartment")
        // Re-map one role by hand.
        _ = try await h.engine.call(.washerConfig(["roles": .object(["extra_rinse": .string("switch.washer_rinse_plus")])]))
        #expect(h.store.meta.washer?.entity(for: "extra_rinse") == "switch.washer_rinse_plus")
        // Start: settings go on the idle washer; remote start is off, so nothing starts.
        let load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(load.mode == "device" && load.applied.map(\.role) == ["water_temperature", "spin", "soil", "detergent"])
        await h.stop()
    }

    @Test func remoteStartOnlyWhenOptedInAndTheMachineAllowsIt() async throws {
        let server = await Self.server()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        let load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(load.applied.last?.role == "start")
        await h.stop()
    }

    // MARK: v0.3.9 (tag v0.3.9)

    static let caps039 = caps + ["washer_pause", "washer_fallback", "clean_to_put_away", "tryon_assign"]

    static func server039() async -> FakeHAServer {
        let server = await server(caps: caps039)
        await server.setIntegrationVersion("0.3.9")
        return server
    }

    static func code(_ error: any Error) -> String? {
        if case .server(let code, _, _)? = error as? HAError { return code }
        return nil
    }

    @Test func pauseAndResumeOnlyWhenTheServerOffersThem() async throws {
        let server = await Self.server039()
        await DemoData.applyScenario(["washer"], to: server)
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.permissions.canPauseLoads)
        // Remote start on and remote control on: the washer runs, so Pause is offered.
        var load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(load.canPause && !load.canResume && !load.paused)
        load = try #require(try await h.engine.call(.loadPause())["load"]?.decode(Load.self))
        #expect(load.paused && load.canResume && !load.canPause && load.phaseLabel == "Paused")
        try await h.until("paused in data") { h.store.meta.load?.canResume == true }
        load = try #require(try await h.engine.call(.loadPause(resume: true))["load"]?.decode(Load.self))
        #expect(!load.paused && load.canPause)
        // Remote control off at the machine: neither is offered, and the server refuses.
        await server.setMachineStatus(WasherStatus(running: true, phase: "washing", job: "wash"), remoteControl: false)
        do {
            _ = try await h.engine.call(.loadPause())
            Issue.record("expected cant_pause")
        } catch { #expect(Self.code(error) == "cant_pause") }
        await h.stop()
        // A 0.3.8 server never sends the flags: no buttons.
        let old = try JSONValue.parse(Data(#"{"id":"l1","wash_bin":"darks","name":"Darks","mode":"device","phase":"washing"}"#.utf8))
            .decode(Load.self)
        #expect(!old.canPause && !old.canResume)
    }

    @Test func membersMayPauseTheLoadToo() async throws {
        let server = await Self.server039()
        await DemoData.applyScenario(["washer"], to: server)
        let admin = try await Harness(server: server)
        try await admin.start()
        _ = try await admin.engine.call(.loadStart("darks"))
        await admin.stop()
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.permissions.canPauseLoads, "load/pause is a tap command")
        #expect(member.store.meta.load?.canPause == true && member.store.meta.washer?.canPause == true)
        _ = try await member.engine.call(.loadPause())
        await member.stop()
    }

    @Test func offlineFallbackShowsTheBannerAndRedetectsWithLiveDevicesOnly() async throws {
        let server = await Self.server039()
        await DemoData.applyScenario(["washer"], to: server)
        let spare = FakeWasherDevice(device: WasherDevice(id: "dev_lg", name: "Basement washer", manufacturer: "LG"),
                                     detect: WasherDetect(profile: "lg", profileName: "LG ThinQ"))
        await server.setWasherDevices([.samsung, spare])
        await server.washerDisappeared()
        let h = try await Harness(server: server)
        try await h.start()
        let washer = try #require(h.store.meta.washer)
        #expect(washer.isDisconnected && washer.mode == "manual")
        #expect(washer.bannerText == "Washer not connected — settings shown as instructions")
        #expect(washer.fallback?.previousMode == "device" && washer.fallback?.deviceID == "dev_samsung")
        #expect(washer.redetect?.devices.map(\.id) == ["dev_lg"], "never the washer that went away")
        #expect(washer.redetect?.powerSensors.map(\.entityID) == ["sensor.washer_plug_power"])
        // The plan carries written steps and says it's offline.
        let plan = try await h.engine.call(.loadPlan("darks")).decode(LoadPlan.self)
        #expect(plan.offline && plan.instructions.first == "Cycle: Normal")
        #expect(plan.instructions.contains("Dry (washer-dryer or dryer): Low, Less dry"))
        // A load now runs on the timer.
        let load = try #require(try await h.engine.call(.loadStart("darks"))["load"]?.decode(Load.self))
        #expect(load.mode == "manual" && load.applied.isEmpty)
        _ = try await h.engine.call(.loadCancel)
        // Re-detect with a power sensor: the fallback clears (it never clears on its own).
        _ = try await h.engine.call(.washerConfig(["mode": .string("power"), "power_entity": .string("sensor.washer_plug_power")]))
        try await h.until("cleared") { h.store.meta.washer?.isDisconnected == false }
        #expect(h.store.meta.washer?.mode == "power")
        await h.stop()
        // Members get the banner text but nothing to re-detect with.
        await server.setWasher { $0.mode = "device" }
        await server.washerDisappeared()
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.meta.washer?.isDisconnected == true && member.store.meta.washer?.redetect == nil)
        await member.stop()
    }

    @Test func cleanCountComesFromTheServerSensorWithALocalFallback() async throws {
        let server = await Self.server039()
        let h = try await Harness(server: server)
        try await h.start()
        _ = try await h.engine.call(.loadStart("darks"))
        _ = try await h.engine.call(.loadDone("all"))
        try await h.until("sensor read") { h.store.cleanSensor?.count == 2 }
        #expect(h.store.cleanToPutAwayCount == 2 && h.store.cleanSensor?.byPerson == ["person.sam": 1, "person.alex": 1])
        await h.stop()
        // A member sees their own person's count from `by_person`.
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        try await member.until("member sensor") { member.store.cleanSensor != nil }
        #expect(member.store.cleanToPutAwayCount == 1)
        await member.stop()
        // Before 0.3.9 there's no sensor: counted locally.
        await server.setCapabilities(Self.caps)
        let old = try await Harness(server: server)
        try await old.start()
        await old.engine.refreshCleanSensor()
        #expect(old.store.cleanSensor == nil && old.store.cleanToPutAwayCount == 2)
        await old.stop()
    }

    @Test func whoseWasThisAssignsAnUnassignedCardFirst() async throws {
        let server = await Self.server039()
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.meta.me == nil, "this admin isn't a household person")
        let card = try #require(h.store.purchaseCard("c1"))
        #expect(h.store.permissions.canTryOnReturn(card) && !h.store.permissions.needsAssignBeforeTryOn(card))
        do {
            _ = try await h.engine.call(.tryonFromCard("c1"))
            Issue.record("expected owner_needed")
        } catch { #expect(Self.code(error) == "owner_needed") }
        let result = try await h.engine.call(.tryonFromCard("c1", owner: "person.sam"))
        #expect(result["card"]?["owner"]?.stringValue == "person.sam")
        #expect(result["tryon"]?["owner"]?.stringValue == "person.sam")
        await h.stop()
        // A member: `data.me` is their person, and they can only say it was theirs.
        let member = try await Harness(token: "member-token", server: server)
        try await member.start()
        #expect(member.store.meta.me == "person.alex")
        let p = Permissions(role: .member, owner: "person.alex", capabilities: Self.caps039, wardrobeEnabled: true)
        #expect(p.canTryOnReturn(PurchaseCard(id: "x", store: "S", storeKey: "s", currency: "USD", name: "X")))
        await member.stop()
        // Before 0.3.9: assign it first.
        let old = Permissions(role: .admin, owner: nil, capabilities: Self.caps, wardrobeEnabled: true)
        #expect(!old.canTryOnReturn(card) && old.needsAssignBeforeTryOn(card))
    }

    @Test func unownedGarmentsAreCounted() async throws {
        let server = await Self.server039()
        await server.externalEdit("g1") { $0.owner = nil }
        let h = try await Harness(server: server)
        try await h.start()
        #expect(h.store.meta.unownedGarments == 1)
        await h.stop()
    }
}
