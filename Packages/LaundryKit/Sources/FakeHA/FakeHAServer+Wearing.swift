import Foundation
import LaundryAPI

/// Laundry Hub 0.3.28 (`wearing_today`): what a person has on today, as wearing.py does it.
extension FakeHAServer {
    /// Today's pick, and where each garment it took out was before.
    struct WearingPick {
        var garmentIDs: [String]
        var setAt: Date
        var moved: [String: Garment]
    }

    func wearingView(_ owner: String) -> WearingToday? {
        guard let pick = wearingPicks[owner], Calendar.current.isDate(pick.setAt, inSameDayAs: clock()) else { return nil }
        let worn = pick.garmentIDs.filter { garments[$0]?.isOut == true && garments[$0]?.isActive == true }
        return worn.isEmpty ? nil : WearingToday(garmentIDs: worn, setAt: HADate.string(pick.setAt))
    }

    /// v0.3.31 (wearing.py `worn_since`, shortened): in today's pick; without one, taken out and not put on the pile.
    func isWorn(_ g: Garment) -> Bool {
        guard capabilities.contains(Capability.flowWearing), g.isOut, g.isActive else { return false }
        if let owner = g.owner, let pick = wearingView(owner) { return pick.garmentIDs.contains(g.id) }
        return g.v3.out?.pile == false
    }

    func v0328Wearing(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        let p = command.params
        switch command.name {
        case "wearing/set":
            try requireCapability(Capability.wearingToday)
            let owner = try ownerFor(p, user)
            let ids = p["garment_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            guard ids.count <= WearingToday.maxGarments else {
                throw Failure(code: "invalid_format", message: "Up to \(WearingToday.maxGarments) garments")
            }
            for id in ids {
                guard let g = garments[id] else { throw Failure(code: "unknown_garment", message: "Unknown garment") }
                guard g.owner == owner, g.isActive else {
                    throw Failure(code: "not_wearable", message: "\(g.name) isn't one of this person's active garments")
                }
            }
            let now = clock()
            var moved = wearingPicks[owner]?.moved ?? [:]
            // Taken off the list before its wear counted: back where it was.
            for (id, before) in moved where !ids.contains(id) {
                moved[id] = nil
                guard var g = garments[id], g.isOut, g.v3.out?.wearLogged != true, g.v3.out?.pile != true else { continue }
                g.state = before.state
                g.location = before.location
                g.v3.out = nil
                garments[id] = bump(g)
            }
            // Off the list but still out: on the pile now.
            for id in wearingPicks[owner]?.garmentIDs ?? [] where !ids.contains(id) {
                guard var g = garments[id], g.isOut else { continue }
                g.v3.out?.pile = true
                garments[id] = bump(g)
            }
            for id in ids {
                guard var g = garments[id] else { continue }
                guard !g.isOut else {
                    garments[id] = bump(g)  // its step changes, so its rev does too
                    continue
                }
                moved[id] = g
                g.state = GarmentState.wearing.rawValue
                g.location = nil
                g.v3.out = OutInfo(since: HADate.string(now))
                g.stateSource = "manual"
                garments[id] = bump(g)
            }
            wearingPicks[owner] = ids.isEmpty ? nil : WearingPick(garmentIDs: ids, setAt: now, moved: moved)
            broadcastChanged()
            return ["owner": .string(owner), "wearing": try wearingView(owner).map(JSONValue.from) ?? .null]

        case "outfit_card":
            try requireCapability(Capability.wearingToday)
            let people = try (p["people"]?.arrayValue?.compactMap(\.stringValue) ?? []).map { owner -> JSONValue in
                guard user.role == .admin || user.owner == owner else {
                    return ["owner": .string(owner), "allowed": false]
                }
                return ["owner": .string(owner), "allowed": true, "can_pick": true,
                        "wearing": try wearingView(owner).map(JSONValue.from) ?? .null]
            }
            return ["enabled": true, "people": .array(people)]

        default:
            return nil
        }
    }
}
