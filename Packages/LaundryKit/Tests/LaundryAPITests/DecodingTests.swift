import Foundation
import Testing
@testable import LaundryAPI

func fixture(_ name: String) throws -> JSONValue {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSONValue.parse(Data(contentsOf: url))
}

@Suite("Decoding v0.2.3 responses")
struct DecodingTests {
    @Test func apiInfoAdmin() throws {
        let info = try fixture("api_info_admin").decode(APIInfo.self)
        #expect(info.apiVersion == 1)
        #expect(info.integrationVersion == "0.2.3")
        #expect(info.role == .admin)
        #expect(info.owner == nil)
        #expect(info.appAccess == "household")
        #expect(info.rev == 412)
        #expect(info.has(Capability.phoneTap) && info.has(Capability.ifRev))
        #expect(info.isSupported)
    }

    @Test func apiInfoMemberIgnoresUnknownFields() throws {
        let info = try fixture("api_info_member").decode(APIInfo.self)
        #expect(info.role == .member)
        #expect(info.owner == "person.alex")
        #expect(!info.has(Capability.purchases))
    }

    @Test func unsupportedVersion() throws {
        let info = try JSONValue.parse(Data(#"{"api_version": 2}"#.utf8)).decode(APIInfo.self)
        #expect(!info.isSupported)
    }

    @Test func dataAdmin() throws {
        let snapshot = try fixture("data_admin").decode(Snapshot.self)
        #expect(snapshot.rev == 412)
        #expect(snapshot.garments.count == 2)
        let cardigan = try #require(snapshot.garments.first)
        #expect(cardigan.uids == ["04A1B2C3D4E5F6"])
        #expect(cardigan.washBin == "01JDBINDARKS")
        #expect(cardigan.garmentState == .putAway)
        #expect(cardigan.locationKey == .closet1)
        #expect(cardigan.rev == 401)
        #expect(cardigan.photoURLs?.count == 2)
        #expect(cardigan.coverThumbURL == "/api/laundry_hub/photos/01JDPHOTO1.thumb.jpg?authSig=def")
        #expect(cardigan.size?.label == "M")
        #expect(cardigan.purchase?.price == 89)
        #expect(cardigan.description?.colors?.first?.name == "navy")
        #expect(cardigan.description?.sleeveLength == "long")
        #expect(cardigan.isLocked("colors"))
        #expect(!cardigan.isLocked("type"))
        #expect(cardigan.descriptionAI["colors"] != nil)
        #expect(cardigan.lastSeen?.station == "closet_1")
        #expect(HADate.parse(cardigan.lastSeen?.time) != nil)
        #expect(cardigan.recentTaps.count == 2)

        let hoodie = snapshot.garments[1]
        #expect(hoodie.missing)
        #expect(hoodie.description == nil)
        #expect(hoodie.lastSeen == nil)

        #expect(snapshot.washBins.map(\.name) == ["Darks", "Lights & whites"])
        #expect(snapshot.washBins[0].color == [40, 40, 160])
        #expect(snapshot.dryTypes.count == 2)
        #expect(snapshot.unknownTags.first?.uid == "11223344")
        #expect(snapshot.unknownTags.first?.count == 2)
        #expect(snapshot.meta.stationHealth.count == 3)
        #expect(snapshot.meta.stationHealth[1].online == nil)
        #expect(snapshot.meta.owners["person.alex"]?.workLabel == "School")
        #expect(snapshot.meta.wardrobe.enabled)
        #expect(snapshot.meta.taxonomy?.types == ["top", "bottom"])
        #expect(snapshot.meta.purchases?.cards.first?.unitPrice == 24.95)
        #expect(snapshot.meta.purchases?.cards.first?.isWaiting == true)
        #expect(snapshot.meta.purchases?.archived.first?.isArchived == true)
        #expect(snapshot.meta.purchases?.uniformOffers.first?.count == 2)
        #expect(snapshot.meta.persons.count == 2)
        #expect(snapshot.meta.role == .admin)
    }

    @Test func dataMember() throws {
        let snapshot = try fixture("data_member").decode(Snapshot.self)
        #expect(snapshot.meta.role == .member)
        #expect(snapshot.unknownTags.isEmpty)
        #expect(snapshot.meta.lastUnknown == nil || snapshot.meta.lastUnknown == .null)
        #expect(snapshot.meta.taxonomy == nil)
        #expect(snapshot.meta.purchases?.mine.first?.status == "matched")
        #expect(snapshot.meta.purchases?.cards.isEmpty == true)
        // Wardrobe fields missing for this garment: server defaults.
        #expect(snapshot.garments[0].descriptionProvenance.isEmpty)
    }

    @Test func changes() throws {
        let changes = try fixture("changes").decode(Changes.self)
        #expect(!changes.reset)
        #expect(changes.rev == 420)
        #expect(changes.garments.first?.name == "Navy cardigan (wool)")
        #expect(changes.garments.first?.recentTaps.first?.station == "phone:Kitchen")
        #expect(changes.zones.first?.name == "Reds")
        #expect(changes.unknownTags.first?.uid == "55667788")
        #expect(changes.purchaseCards.first?.status == "matched")
        // The unknown "outfit" kind from a future server is skipped.
        #expect(changes.tombstones.map(\.kind) == [.garment, .unknownTag, .purchaseCard])
        #expect(changes.tombstones.allSatisfy { $0.deleted })
    }

    @Test func changesReset() throws {
        let changes = try fixture("changes_reset").decode(Changes.self)
        #expect(changes.reset)
        #expect(changes.rev == 9000)
    }

    @Test func taps() throws {
        let unknown = try fixture("tap_unknown").decode(TapResult.self)
        #expect(!unknown.known)
        #expect(unknown.uid == "99AABBCC")
        #expect(unknown.availableActions.isEmpty)

        let known = try fixture("tap_known").decode(TapResult.self)
        #expect(known.known)
        #expect(known.garment?.name == "Navy cardigan")
        #expect(known.availableActions.map(\.id) == ["put_away:closet_1", "put_away:closet_2", "in_wash:01JDBINDARKS", "drying:01JDDRYFLAT"])
        let zones = [Zone(id: "01JDBINDARKS", type: "wash_bin", name: "Darks", color: [0, 0, 0]),
                     Zone(id: "01JDDRYFLAT", type: "dry_type", name: "Lay flat", color: [0, 0, 0])]
        #expect(known.availableActions.map { $0.title(zones: zones) } == ["Put away in Closet 1", "Put away in Closet 2", "Into Darks", "Lay flat"])

        let applied = try fixture("tap_applied").decode(TapResult.self)
        #expect(applied.applied == "in_wash:01JDBINDARKS")
        #expect(applied.eventType == "in_wash")
        #expect(applied.repeat == false)
        #expect(applied.garment?.rev == 422)
    }

    @Test func events() throws {
        let changed = LaundryEvent(json: try fixture("event_changed"))
        #expect(changed.changed)
        #expect(changed.rev == 413)
        #expect(changed.tap == nil)

        let tap = LaundryEvent(json: try fixture("event_tap"))
        #expect(tap.tap?.eventType == "put_away")
        #expect(tap.tap?.station == "phone:Kitchen")
        #expect(tap.rev == 413)
        #expect(Station.label(tap.tap?.station) == "iPhone (Kitchen)")
    }

    @Test func roundTripKeepsFields() throws {
        let snapshot = try fixture("data_admin").decode(Snapshot.self)
        let again = try JSONValue.from(snapshot).decode(Snapshot.self)
        #expect(again == snapshot)
    }

    @Test(arguments: [
        ("2026-11-27T18:02:11.482913+00:00", 1_795_802_531.482),
        ("2026-11-27T18:02:11+00:00", 1_795_802_531.0),
        ("2026-11-27T18:02:11Z", 1_795_802_531.0),
        ("2026-11-27T18:02:11", 1_795_802_531.0),
    ])
    func dates(text: String, expected: Double) throws {
        let date = try #require(HADate.parse(text))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.01)
    }

    @Test func plainDate() {
        #expect(HADate.parse("2026-11-27") != nil)
        #expect(HADate.parse(nil) == nil)
        #expect(HADate.parse("not a date") == nil)
    }
}
