import Foundation
import Testing
@testable import LaundryAPI

/// The v0.3.7 / v0.3.8 shapes from docs/app-api.md, decoded leniently.
@Suite("Server v0.3.7–v0.3.8 shapes")
struct LaundryDecodingTests {
    func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test func garmentCareFields() throws {
        let g = try decode(Garment.self, """
        {"id": "g1", "uids": [], "name": "Navy tee", "wash_bin": "darks", "dry_type": "hang", "state": "put_away",
         "care_status": "to_confirm",
         "care_suggestion": {"wash_bin": "darks", "dry_type": "hang", "confidence": 0.62, "source": "ai",
                             "reasons": ["navy", "cotton"], "label": "Darks · Hang rod", "asked": true, "undo_bin": "colors"},
         "care_confirmed": {"wash_bin": true, "dry_type": false}}
        """)
        #expect(g.v3.careToConfirm && g.v3.careDone == CareConfirmed(washBin: true, dryType: false))
        let s = try #require(g.v3.careSuggestion)
        #expect(s.label == "Darks · Hang rod" && s.asked && s.undoBin == "colors" && !s.isSure)
        #expect(s.detailText == "Suggested by AI · 62% sure · navy, cotton")
        #expect(s.rowText == "Suggested: Darks · Hang rod · 62% sure")
        // Before 0.3.7: no fields, so confirmed.
        let old = try decode(Garment.self, #"{"id": "g2", "uids": [], "name": "Old", "wash_bin": "a", "dry_type": "b"}"#)
        #expect(!old.v3.careToConfirm && old.v3.careDone.all)
        // 0.3.7 without care_confirmed: both open.
        let v037 = try decode(Garment.self, #"{"id": "g3", "uids": [], "name": "x", "wash_bin": "a", "dry_type": "b", "care_status": "to_confirm"}"#)
        #expect(v037.v3.careDone == .none)
    }

    @Test func theDocsLoadPlan() throws {
        let plan = try decode(LoadPlan.self, """
        {"wash_bin": "darks", "name": "Darks", "count": 12, "wash": {"cycle": "Normal", "water_temperature": "cold", "spin": "medium"},
         "wash_summary": "Normal · Cold · Medium spin · Detergent standard",
         "notes": "Inside out; wash with like colours", "cycle_minutes": 60, "suggested": 1, "combo": true,
         "machine": {"count": 9, "garments": [{"id": "g1", "name": "Black leggings", "owner": "person.alex", "dry_type": "low",
                     "photo": "a.jpg", "photo_url": "/x", "suggested": false}], "heat": "low", "dryness": "normal", "minutes": 60,
                     "label": "Low, Normal dry", "reason": "Low because of the Black leggings", "text": "Dry in machine: 9 (Low, Normal dry)"},
         "take_out": {"count": 3, "label": "hang 2, lay flat 1", "text": "Take out before drying: 3 — hang 2, lay flat 1",
                      "groups": [{"dry_type": "hang", "name": "Hang rod", "method": "hang", "instructions": "Hang it", "count": 2,
                                  "garments": [{"id": "g2", "name": "Jeans", "suggested": true}]}]}}
        """)
        #expect(plan.settingsLine == "Normal · Cold · Medium spin · Detergent standard · about 60 min")
        #expect(plan.machine.reason == "Low because of the Black leggings" && plan.machine.garments.first?.dryType == "low")
        #expect(plan.takeOut.groups.first?.garments.first?.suggested == true)
        #expect(plan.wash.spin == "medium" && plan.wash.detergent == "standard", "missing settings get defaults")
    }

    @Test func memberLoadAndWasher() throws {
        let meta = try decode(SnapshotMeta.self, """
        {"care_rules": [{"id": "r1", "key": {"color": "red"}, "wash_bin": "reds", "dry_type": null, "uses": 2, "text": "red → Reds"}],
         "washer": {"mode": "device", "combo": true, "status": {"running": true, "phase": "washing", "job": "rinse", "ends": null},
                    "profile_name": "Samsung SmartThings"},
         "load": {"id": "L1", "wash_bin": "darks", "name": "Darks", "mode": "device", "combo": true, "phase": "washing",
                  "dry": {"heat": "low", "dryness": "normal", "minutes": 60, "label": "Low, Normal dry", "reason": ""},
                  "applied": [{"role": "spin", "value": "medium"}, {"role": "bubble_soak", "value": true}],
                  "machine": [{"id": "g1", "name": "Mine"}], "take_out": [], "take_out_text": null,
                  "machine_count": 9, "take_out_count": 3, "status": {"running": true}}}
        """)
        #expect(meta.careRules.first?.text == "red → Reds" && meta.careRules.first?.dryType == nil)
        let washer = try #require(meta.washer)
        #expect(washer.memberLine == "Washer: device · washer-dryer" && washer.status?.nowText == "Now: rinse")
        #expect(washer.roles.isEmpty && !washer.isDisconnected, "0.3.8 sends no `fallback`")
        let load = try #require(meta.load)
        #expect(load.machineTotal == 9 && load.takeOutTotal == 3 && load.takeOutText == nil)
        #expect(load.machineText == "Dry in machine: 9 (Low, Normal dry)")
        #expect(load.takeOutLine == "Take out before drying: 3")
        #expect(load.applied.map(\.value) == ["medium", "on"])
        #expect(load.modeLabel == "Following the washer · washer-dryer")
    }

    @Test func zoneSettingsBothKinds() throws {
        let bin = try decode(Zone.self, """
        {"id": "darks", "type": "wash_bin", "name": "Darks", "color": [0,0,0],
         "settings": {"cycle": "Normal", "water_temperature": "cold", "spin": "medium", "soil": "normal", "detergent": "standard",
                      "softener": "none", "bubble_soak": false, "extra_rinse": false, "wrinkle_prevent": false, "cycle_minutes": 60,
                      "notes": "Inside out"}, "summary": "Normal · Cold · Medium spin · Detergent standard"}
        """)
        #expect(bin.washSettings?.notes == "Inside out" && bin.summary?.hasPrefix("Normal") == true)
        let dry = try decode(Zone.self, """
        {"id": "hang", "type": "dry_type", "name": "Hang rod", "color": [0,0,0],
         "settings": {"method": "hang", "cycle": "", "heat": null, "dryness": null, "minutes": null, "instructions": "Hang it"}}
        """)
        var edited = try #require(dry.drySettings)
        #expect(!edited.isMachine && edited.instructions == "Hang it")
        edited.method = "machine"
        edited.heat = "low"
        #expect(edited.changes(from: dry.drySettings!) == ["method": .string("machine"), "heat": .string("low")])
    }

    @Test func carePolicies() {
        let member = Permissions(role: .member, owner: "person.alex", capabilities: ["care_suggest", "loads"], wardrobeEnabled: true)
        let mine = Garment(id: "g1", uids: [], name: "x", owner: "person.alex", washBin: "a", dryType: "b")
        let theirs = Garment(id: "g2", uids: [], name: "y", owner: "person.sam", washBin: "a", dryType: "b")
        #expect(member.allows(.careConfirm(mine.id), garment: mine) && !member.allows(.careConfirm(theirs.id), garment: theirs))
        #expect(member.allows(.careBulkConfirm(acceptHigh: true)) && !member.allows(.careRuleDelete("r")))
        #expect(member.allows(.loadStart("darks")) && !member.allows(.zoneSettings("darks", [:])) && !member.allows(.washerConfig()))
        #expect(LaundryCommand.revFree.contains("care/confirm"))
        #expect(LaundryCommand.careConfirm("g", fields: [.washBin, .dryType]).params["fields"] == nil, "both = the default")
    }

    /// v0.3.9 shapes, as docs/app-api.md at tag v0.3.9 writes them.
    @Test func v039WasherLoadPlanAndSnapshotFields() throws {
        let meta = try decode(SnapshotMeta.self, """
        {"me": "person.heather", "unowned_garments": 3,
         "washer": {"mode": "manual", "combo": true, "can_pause": false, "can_resume": false,
                    "fallback": {"since": "2026-11-29T10:00:00+00:00", "previous_mode": "device",
                                 "device_name": "Washer", "device_id": "dev1"},
                    "offline_text": "Washer not connected — settings shown as instructions",
                    "redetect": {"devices": [{"id": "dev2", "name": "New washer", "manufacturer": "LG", "model": null, "profile": "lg"}],
                                 "power_sensors": [{"entity_id": "sensor.plug_power", "name": "Plug power"}]}},
         "load": {"id": "L1", "wash_bin": "darks", "name": "Darks", "mode": "device", "phase": "washing",
                  "can_pause": false, "can_resume": true, "paused": true},
         "owners": {"person.heather": {"owner": "person.heather", "work_label": "Work"}}}
        """)
        #expect(meta.me == "person.heather" && meta.unownedGarments == 3)
        let washer = try #require(meta.washer)
        #expect(washer.isDisconnected && washer.bannerText == "Washer not connected — settings shown as instructions")
        #expect(washer.fallback?.deviceName == "Washer" && washer.redetect?.devices.first?.id == "dev2")
        #expect(washer.redetect?.powerSensors.first?.name == "Plug power")
        let load = try #require(meta.load)
        #expect(load.canResume && load.paused && load.phaseLabel == "Paused")
        #expect(meta.owners["person.heather"]?.workLabel == "Work")
        let plan = try decode(LoadPlan.self, """
        {"wash_bin": "darks", "name": "Darks", "count": 2, "instructions": ["Cycle: Normal", "Spin: Medium"], "offline": true}
        """)
        #expect(plan.offline && plan.instructions == ["Cycle: Normal", "Spin: Medium"])
        let sensor = try #require(CleanSensorReading(state: try JSONValue.parse(Data("""
        {"entity_id": "sensor.laundry_hub_clean_to_put_away", "state": "4",
         "attributes": {"garments": ["Grey hoodie"], "by_person": {"person.heather": 3}, "truncated": false}}
        """.utf8))))
        #expect(sensor.count == 4 && sensor.byPerson == ["person.heather": 3] && sensor.names == ["Grey hoodie"])
        #expect(CleanSensorReading(state: ["state": "unavailable"]) == nil)
        #expect(LaundryCommand.loadPause(resume: true).params["resume"] == .bool(true))
        #expect(LaundryCommand.loadPause().params.isEmpty)
        #expect(LaundryCommand.tryonFromCard("c1", owner: "person.sam").params["owner"] == .string("person.sam"))
        #expect(Compatibility.isKnownErrorCode("cant_pause") && Compatibility.isKnownErrorCode("owner_needed"))
    }

    /// v0.3.10–v0.3.13 shapes, as docs/app-api.md at tag v0.3.13 writes them.
    @Test func v0313WasherShapes() throws {
        let washer = try decode(WasherConfig.self, """
        {"mode": "device", "device_id": "dev1", "device_name": "Washer", "remote_start": true, "remote_start_allowed": true,
         "power_quiet_minutes": 5, "power_dry_watts": 700, "power_candidates": [],
         "roles_text": "14 of 19 roles filled · 5 not available on this washer", "roles_filled": 14, "roles_total": 19,
         "roles_missing": ["Extra rinse", "Dryer heat", "Dryness level", "Dry time"],
         "roles_derived": [{"role": "time_remaining", "from": "completion_time", "label": "Time remaining",
                            "text": "Calculated from Completion time"}]}
        """)
        #expect(washer.remoteStartAllowed == true && washer.powerDryWatts == 700)
        #expect(washer.rolesLine == "14 of 19 roles filled · 1 calculated · 4 not available")
        // Round trip through the cache keeps the summary.
        let again = try JSONDecoder.laundry.decode(WasherConfig.self, from: JSONEncoder.laundry.encode(washer))
        #expect(again.rolesSummary == washer.rolesSummary && again.remoteStartAllowed == true)
        let search = try decode(WasherSearch.self, """
        {"devices": [{"id": "d1", "name": "Washer", "manufacturer": "Samsung", "model": "WD53", "profile": "smartthings",
                      "integration": "SmartThings", "roles_filled": 14, "roles_total": 19, "combo": true, "candidate": true, "best": true}],
         "others": [{"id": "d2", "name": "TV", "integration": "Cast", "roles_filled": 0, "roles_total": 19, "candidate": false}],
         "reason": null, "power_sensors": [{"entity_id": "sensor.span_laundry", "name": "Laundry", "likely": true, "span": true}]}
        """)
        #expect(search.devices.first?.best == true && search.others.first?.candidate == false)
        #expect(search.powerSensors.first?.isSpan == true, "0.3.11 flags map to source")
        let candidate = try decode(PowerCandidate.self, #"{"entity_id": "sensor.plug", "name": "Plug", "watts": 412.5, "source": "likely"}"#)
        #expect(candidate.label == "Plug · 412.5 W")
        let plan = try decode(LoadPlan.self, """
        {"wash_bin": "darks", "name": "Darks", "count": 2,
         "machine": {"count": 2, "label": "Low, Less dry", "by_hand": true, "hand_text": "Set drying on the washer: Low · Less dry · 60 min"}}
        """)
        #expect(plan.machine.byHand && plan.machine.handText.hasPrefix("Set drying on the washer"))
        let load = try decode(Load.self, #"{"id": "l", "wash_bin": "darks", "name": "Darks", "dry": {"by_hand": true, "hand_text": "Set drying"}}"#)
        #expect(load.dry.byHand == true && load.dry.handText == "Set drying")
        let suggestion = try decode(CareSuggestion.self, """
        {"wash_bin": "reds", "undo_bin": "darks", "learned": {"event_id": "01J", "previous_bin": "darks", "wash_bin": "reds", "rule_id": "r1"}}
        """)
        #expect(suggestion.learned?.eventID == "01J" && suggestion.learned?.ruleID == "r1")
        #expect(LaundryCommand.loadStart("darks", confirmRemoteStart: true).params["confirm_remote_start"] == .bool(true))
        #expect(LaundryCommand.loadStart("darks").params["confirm_remote_start"] == nil)
        #expect(LaundryCommand.careUndoLearned("g", eventID: "e").params == ["garment_id": "g", "event_id": "e"])
    }
}
