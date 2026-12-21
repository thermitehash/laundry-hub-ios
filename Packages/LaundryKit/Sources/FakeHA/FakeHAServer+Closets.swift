import Foundation
import LaundryAPI

/// Laundry Hub 0.3.19: closets and wash bins managed from the app
/// (`manage_closets`, `manage_bins`). Closets live in `zones` with `type: "closet"`,
/// the way the app caches them.
extension FakeHAServer {
    static let closetNameMax = 40
    static let maxClosets = 30

    /// The server's closets in order (seeded with the two defaults the first time).
    func closetRecords() -> [Zone] {
        var list = zones.values.filter { $0.type == ZoneType.closet }
        if list.isEmpty {
            for (i, id) in Station.defaultClosets.enumerated() {
                zones[id] = bump(Zone(id: id, type: ZoneType.closet, name: "Closet \(i + 1)", color: [128, 128, 128], order: i))
            }
            list = zones.values.filter { $0.type == ZoneType.closet }
        }
        return list.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    /// A closet id the server knows (the defaults before 0.3.19).
    func isKnownCloset(_ id: String?) -> Bool {
        guard let id, Station.isCloset(id) else { return false }
        guard capabilities.contains(Capability.manageClosets) else { return Station.defaultClosets.contains(id) }
        return closetRecords().contains { $0.id == id }
    }

    /// v0.3.20: the closet assigned to this person.
    func defaultCloset(for owner: String?) -> String? {
        guard let owner, capabilities.contains(Capability.closetPeople) else { return nil }
        return closetRecords().first { $0.people.contains(owner) }?.id
    }

    func knownClosetIDs() -> [String] {
        capabilities.contains(Capability.manageClosets) ? closetRecords().map(\.id) : Station.defaultClosets
    }

    /// Closets with their usage counts, as `data.closets` sends them.
    func closetViews() -> [Zone] {
        closetRecords().map { closet in
            var z = closet
            z.usage = garments.values.filter { $0.state == GarmentState.putAway.rawValue && $0.location == closet.id }.count
            return z
        }
    }

    private func cleanName(_ raw: String?, taken: [Zone], except id: String? = nil) throws -> String {
        let text = (raw ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, text.count <= Self.closetNameMax else {
            throw Failure(code: "zone_name_invalid", message: "Names are 1 to \(Self.closetNameMax) characters")
        }
        if taken.contains(where: { $0.id != id && $0.name.lowercased() == text.lowercased() }) {
            throw Failure(code: "zone_name_taken", message: "\(text) already exists")
        }
        return text
    }

    func v0319Closets(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        case "closet/create":
            try requireCapability(Capability.manageClosets)
            try requireAdmin(user)
            let list = closetRecords()
            guard list.count < Self.maxClosets else { throw Failure(code: "too_many_closets", message: "Up to \(Self.maxClosets) closets") }
            let name = try cleanName(p["name"]?.stringValue, taken: list)
            idCounter += 1
            let closet = bump(Zone(id: "closet_\(rev + 5000 + idCounter)", type: ZoneType.closet, name: name,
                                   color: [128, 128, 128], order: (list.map(\.order).max() ?? -1) + 1))
            zones[closet.id] = closet
            broadcastChanged()
            return try JSONValue.from(closet)

        case "closet/rename":
            try requireCapability(Capability.manageClosets)
            try requireAdmin(user)
            let list = closetRecords()
            guard let id = p["closet_id"]?.stringValue, var closet = list.first(where: { $0.id == id }) else {
                throw Failure(code: "unknown_closet", message: "Unknown closet")
            }
            closet.name = try cleanName(p["name"]?.stringValue, taken: list, except: id)
            closet = bump(closet)
            zones[id] = closet
            broadcastChanged()
            return try JSONValue.from(closet)

        case "closet/delete":
            try requireCapability(Capability.manageClosets)
            try requireAdmin(user)
            let list = closetRecords()
            guard let id = p["closet_id"]?.stringValue, list.contains(where: { $0.id == id }) else {
                throw Failure(code: "unknown_closet", message: "Unknown closet")
            }
            guard list.count > 1 else { throw Failure(code: "last_closet", message: "Keep at least one closet") }
            let inside = garments.values.filter { $0.state == GarmentState.putAway.rawValue && $0.location == id }
            var moveTo = p["move_to"]?.stringValue
            if moveTo == nil, !inside.isEmpty {
                throw Failure(code: "closet_not_empty", message: "\(inside.count) garments are in it; choose where they go")
            }
            if let target = moveTo, !target.isEmpty {
                guard list.contains(where: { $0.id == target }) else { throw Failure(code: "unknown_closet", message: "Unknown closet") }
                guard target != id else { throw Failure(code: "closet_move_same", message: "Choose a different closet") }
            }
            if moveTo == nil { moveTo = list.first { $0.id != id }?.id }
            for var g in inside {
                if moveTo?.isEmpty == false {
                    g.location = moveTo
                } else {
                    // Not put away: tagged ones wait in the laundry room, untagged ones are just clean.
                    g.location = g.isTagged ? Station.laundry : nil
                }
                garments[g.id] = bump(g)
            }
            // v0.3.20: its people get the destination closet.
            if let gone = zones[id], !gone.people.isEmpty, let target = moveTo, !target.isEmpty, var dest = zones[target] {
                dest.people += gone.people.filter { !dest.people.contains($0) }
                zones[target] = bump(dest)
            }
            zones[id] = nil
            tombstone(id, .zone)
            broadcastChanged()
            return ["closet_id": .string(id), "moved": .number(Double(inside.count)), "move_to": JSONValue(moveTo)]

        // v0.3.20 (closet_people): exactly these people's default closet.
        case "closet/assign":
            try requireCapability(Capability.closetPeople)
            try requireAdmin(user)
            let list = closetRecords()
            guard let id = p["closet_id"]?.stringValue, list.contains(where: { $0.id == id }) else {
                throw Failure(code: "unknown_closet", message: "Unknown closet")
            }
            let people = p["people"]?.arrayValue?.compactMap(\.stringValue) ?? []
            if let bad = people.first(where: { !$0.hasPrefix("person.") }) {
                throw Failure(code: "unknown_person", message: "Unknown person: \(bad)")
            }
            for var closet in list {
                let next = closet.id == id ? people : closet.people.filter { !people.contains($0) }
                if next != closet.people {
                    closet.people = next
                    zones[closet.id] = bump(closet)
                }
            }
            broadcastChanged()
            return ["closets": try JSONValue.from(closetViews())]

        case "zone/create":
            try requireCapability(Capability.manageBins)
            try requireAdmin(user)
            let type = p["zone_type"]?.stringValue ?? ""
            guard type == ZoneType.washBin || type == ZoneType.dryType else {
                throw Failure(code: "invalid_format", message: "Unknown zone type")
            }
            let same = zones.values.filter { $0.type == type }
            let name = try cleanName(p["name"]?.stringValue, taken: same)
            let color = p["color"]?.arrayValue?.compactMap(\.intValue) ?? [154, 165, 168]
            idCounter += 1
            let zone = bump(Zone(id: "zone\(rev + 6000 + idCounter)", type: type, name: name, color: color,
                                 order: (same.map(\.order).max() ?? -1) + 1))
            zones[zone.id] = zone
            if let from = p["copy_from"]?.stringValue, let settings = zoneSettings[from] { zoneSettings[zone.id] = settings }
            broadcastChanged()
            return ["zone_id": .string(zone.id)]

        case "zone/update":
            try requireCapability(Capability.manageBins)
            try requireAdmin(user)
            guard let id = p["zone_id"]?.stringValue, var zone = zones[id], zone.type != ZoneType.closet else {
                throw Failure(code: "unknown_zone", message: "Unknown zone")
            }
            if let raw = p["name"]?.stringValue {
                zone.name = try cleanName(raw, taken: zones.values.filter { $0.type == zone.type }, except: id)
            }
            if let color = p["color"]?.arrayValue?.compactMap(\.intValue), color.count == 3 { zone.color = color }
            zones[id] = bump(zone)
            broadcastChanged()
            return ["zone_id": .string(id)]

        case "zone/remove":
            try requireAdmin(user)
            guard let id = p["zone_id"]?.stringValue, let zone = zones[id], zone.type != ZoneType.closet else {
                throw Failure(code: "unknown_zone", message: "Unknown zone")
            }
            guard zones.values.filter({ $0.type == zone.type }).count > 1 else {
                throw Failure(code: "last_zone", message: "Keep at least one besides \(zone.name)")
            }
            let users = garments.values.filter { zone.type == ZoneType.washBin ? $0.washBin == id : $0.dryType == id }
            var moved = 0
            if let target = p["move_to"]?.stringValue {
                guard let to = zones[target], to.type == zone.type else { throw Failure(code: "unknown_zone", message: "Unknown zone") }
                guard target != id else { throw Failure(code: "zone_move_same", message: "Choose a different one to move them to") }
                for var g in users {
                    if zone.type == ZoneType.washBin { g.washBin = target } else { g.dryType = target }
                    garments[g.id] = bump(g)
                }
                moved = users.count
            } else if !users.isEmpty {
                throw Failure(code: "zone_in_use", message: "\(zone.name) is used by \(users.count) garments")
            }
            zones[id] = nil
            zoneSettings[id] = nil
            tombstone(id, .zone)
            broadcastChanged()
            return ["moved": .number(Double(moved))]

        default:
            return nil
        }
    }
}
