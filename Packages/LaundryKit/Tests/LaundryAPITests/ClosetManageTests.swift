import Foundation
import Testing
@testable import LaundryAPI

/// Laundry Hub v0.3.19 (app 1.12): closets as data, added closets in filters and labels,
/// and the new commands' shapes.
@Suite("Server 0.3.19: closets and wash bins (API)", .serialized)
struct ClosetManageTests {
    @Test func snapshotDecodesClosetsAsZones() throws {
        let json = #"""
        {"rev": 3, "garments": [], "wash_bins": [], "dry_types": [], "unknown_tags": [],
         "closets": [{"id": "closet_1", "type": "closet", "name": "Heather's", "order": 0, "usage": 4},
                     {"id": "closet_01jabc", "name": "Hall", "order": 1}]}
        """#
        let snapshot = try JSONDecoder.laundry.decode(Snapshot.self, from: Data(json.utf8))
        #expect(snapshot.closets.map(\.id) == ["closet_1", "closet_01jabc"])
        #expect(snapshot.closets.allSatisfy { $0.type == ZoneType.closet })
        #expect(snapshot.closets.first?.usage == 4)
        // Older servers send no closets.
        let old = try JSONDecoder.laundry.decode(Snapshot.self, from: Data(#"{"rev": 1, "garments": []}"#.utf8))
        #expect(old.closets.isEmpty)
    }

    @Test func changesCarryClosetsAndTheirTombstones() throws {
        let json = #"""
        {"rev": 9, "closets": [{"id": "closet_01x", "name": "Hall"}],
         "deleted": [{"id": "closet_2", "kind": "closet", "rev": 8}, {"id": "g1", "kind": "garment", "rev": 7}]}
        """#
        let changes = try JSONDecoder.laundry.decode(Changes.self, from: Data(json.utf8))
        #expect(changes.zones.map(\.id) == ["closet_01x"] && changes.zones.first?.type == ZoneType.closet)
        #expect(changes.tombstones.contains { $0.id == "closet_2" && $0.kind == .zone })
        #expect(changes.tombstones.contains { $0.id == "g1" && $0.kind == .garment })
    }

    @Test func closetIDsAndLabels() {
        #expect(Station.isCloset("closet_1") && Station.isCloset("closet_01jabc"))
        #expect(!Station.isCloset("closet_") && !Station.isCloset("laundry") && !Station.isCloset(nil))
        Station.setClosets([("closet_1", "Heather's"), ("closet_01jabc", "Hall")])
        defer { Station.setClosets([(Station.closet1, "Closet 1"), (Station.closet2, "Closet 2")]) }
        #expect(Station.closets == ["closet_1", "closet_01jabc"])
        #expect(Station.label("closet_01jabc") == "Hall")
        #expect(LocationKey.closet1.label == "Heather's")
        #expect(Station.closetName("closet_2") == "Closet 2", "a seeded closet keeps its default name")
        #expect(Station.closetName("closet_gone") == "Deleted closet")
        Station.setClosets([])
        #expect(Station.closets == ["closet_1", "closet_01jabc"], "an empty list never wipes the closets")
    }

    @Test func addedClosetsFilterByID() {
        let hall = Garment(id: "1", uids: ["01"], name: "Rain coat", washBin: "darks", dryType: "hang",
                           state: "put_away", location: "closet_01jabc")
        let scarf = Garment(id: "2", uids: [], name: "Scarf", washBin: "darks", dryType: "hang",
                            state: "put_away", location: "closet_2")
        let loose = Garment(id: "3", uids: [], name: "Hat", washBin: "darks", dryType: "hang", state: "put_away")
        #expect(hall.placeKey == "closet_01jabc")
        #expect(scarf.placeKey == "closet_2", "untagged garments moved by hand show their closet")
        #expect(loose.placeKey == LocationKey.clean.rawValue)
        let query = ClosetQuery(garments: [hall, scarf, loose], zoneName: { $0 }, personName: { $0 ?? "" })
        #expect(query.filtered(.closet("closet_01jabc")).map(\.name) == ["Rain coat"])
        #expect(query.count("location", "closet_2", ClosetFilters()) == 1)
    }

    @Test func commandShapes() {
        #expect(LaundryCommand.closetCreate(name: "Hall").params == ["name": "Hall"])
        #expect(LaundryCommand.closetDelete("closet_1", moveTo: "").params == ["closet_id": "closet_1", "move_to": ""])
        #expect(LaundryCommand.closetDelete("closet_1", moveTo: nil).params["move_to"] == nil)
        let create = LaundryCommand.zoneCreate(type: ZoneType.washBin, name: "Towels", color: [1, 2, 3], copyFrom: nil)
        #expect(create.name == "zone/create" && create.params["color"] == [1, 2, 3] && create.params["copy_from"] == nil)
        #expect(LaundryCommand.zoneUpdate("b", name: nil, color: [4, 5, 6]).params == ["zone_id": "b", "color": [4, 5, 6]])
        #expect(LaundryCommand.zoneRemove("b", moveTo: "c").params == ["zone_id": "b", "move_to": "c"])
        #expect(LaundryCommand.manualState("g", "put_away", closet: "closet_2").params["closet"] == "closet_2")
        #expect(LaundryCommand.manualState("g", "to_laundry").params["closet"] == nil)
    }

    @Test func permissionsGateOnCapabilityAndRole() {
        let caps = [Capability.manageClosets, Capability.manageBins]
        let admin = Permissions(role: .admin, owner: nil, capabilities: caps, wardrobeEnabled: true)
        let member = Permissions(role: .member, owner: "person.alex", capabilities: caps, wardrobeEnabled: true)
        let old = Permissions(role: .admin, owner: nil, capabilities: [], wardrobeEnabled: true)
        #expect(admin.canManageClosets && admin.canManageBins && admin.hasManageClosets)
        #expect(!member.canManageClosets && !member.canManageBins && member.hasManageClosets)
        #expect(!old.canManageClosets && !old.canManageBins && !old.hasManageClosets)
        #expect(Policy.of("closet/delete") == .admin && Policy.of("zone/create") == .admin)
    }
}
