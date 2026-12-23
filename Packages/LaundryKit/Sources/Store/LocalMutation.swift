import Foundation
import LaundryAPI

/// The records a mutation can touch, as the UI sees them.
public struct CatalogState: Sendable, Hashable {
    public var garments: [String: Garment] = [:]
    public var zones: [String: Zone] = [:]
    public var unknownTags: [String: UnknownTag] = [:]
    public var cards: [String: PurchaseCard] = [:]

    public init() {}
}

/// Optimistic local effect of a queued command: what the server will do,
/// applied right away so the UI updates offline. Every mutation is
/// idempotent; the authoritative result replaces it when the server answers.
public enum LocalMutation {
    public static func apply(_ command: LaundryCommand, to state: inout CatalogState, now: Date = .now,
                             photoURL: (String) -> URL? = { _ in nil }) {
        let before = state.garments
        applyEffect(command, to: &state, now: now, photoURL: photoURL)
        // v0.3.15: a garment that moved gets an optimistic flow step until the server's
        // record (with its own `flow`) replaces it. Only moved garments: the rest keep the
        // server's value untouched.
        for (id, g) in state.garments {
            let old = before[id]
            guard old == nil || old?.state != g.state || old?.location != g.location || old?.lifecycle != g.lifecycle
                || old?.v3.out?.pile != g.v3.out?.pile  // v0.3.31: put on, or taken off onto the pile
            else { continue }
            var stamped = g
            stamped.v3.flow = g.predictedFlow
            stamped.v3.toPutAway = g.predictedToPutAway
            state.garments[id] = stamped
        }
    }

    private static func applyEffect(_ command: LaundryCommand, to state: inout CatalogState, now: Date,
                                    photoURL: (String) -> URL?) {
        let p = command.params
        let id = command.garmentID
        switch command.name {
        case "garment/create":
            guard let id = p["local_id"]?.stringValue else { return }
            let location = p["location"]?.stringValue
            var garment = Garment(
                id: id, uids: [p["uid"]?.stringValue].compactMap { $0 }.filter { !$0.isEmpty }, name: p["name"]?.stringValue ?? "",
                owner: p["owner"]?.stringValue, washBin: p["wash_bin"]?.stringValue ?? "",
                dryType: p["dry_type"]?.stringValue ?? "", notes: p["notes"]?.stringValue ?? "",
                created: HADate.string(now)
            )
            if let location, !location.isEmpty {
                let isCloset = Station.isCloset(location)
                garment.state = isCloset ? GarmentState.putAway.rawValue : location
                garment.location = isCloset ? location : Station.laundry
            }
            state.garments[id] = garment
            if let uid = garment.uids.first { state.unknownTags[uid] = nil }

        case "garment/update":
            guard let id, var g = state.garments[id] else { return }
            if let v = p["name"]?.stringValue { g.name = v }
            if p["notes"] != nil { g.notes = p["notes"]?.stringValue ?? "" }
            if p["owner"] != nil { g.owner = p["owner"]?.stringValue }
            if let v = p["wash_bin"]?.stringValue { g.washBin = v }
            if let v = p["dry_type"]?.stringValue { g.dryType = v }
            if let v = p["add_uid"]?.stringValue, !g.uids.contains(v) { g.uids.append(v) }
            if let v = p["remove_uid"]?.stringValue, g.uids.count > 1 { g.uids.removeAll { $0 == v } }
            state.garments[id] = g

        case "garment/delete":
            if let id { state.garments[id] = nil }

        // v0.2.8, applied at once while queued.
        case "garment/wear":
            guard let id, var g = state.garments[id] else { return }
            g.wearCount += 1
            g.lastWorn = HADate.string(now)
            g.wornSince = g.lastWorn
            state.garments[id] = g

        case "garment/manual_state":
            guard let id, var g = state.garments[id], !g.isTagged else { return }
            g.state = p["action"]?.stringValue == "to_laundry" ? GarmentState.inWash.rawValue : GarmentState.putAway.rawValue
            g.location = p["closet"]?.stringValue.flatMap { Station.isCloset($0) ? $0 : nil }  // v0.3.19 Move
            g.v3.out = nil  // v0.3.20: ends a standby outing
            g.stateSource = "manual"
            g.stateUpdated = HADate.string(now)
            g.stateConfidence = 1
            g.wornSince = nil
            state.garments[id] = g

        case "garment/remove_tag":
            guard let id, var g = state.garments[id] else { return }
            if let uid = p["uid"]?.stringValue { g.uids.removeAll { $0 == uid } } else { g.uids = [] }
            if !g.isTagged { g.location = nil }
            state.garments[id] = g

        case "garment/attach_tag":
            guard let id, var g = state.garments[id], let uid = p["uid"]?.stringValue else { return }
            if p["replace"]?.boolValue == true { g.uids = [] }
            if p["move"]?.boolValue == true {
                for (otherID, var other) in state.garments where otherID != id && other.uids.contains(uid) {
                    other.uids.removeAll { $0 == uid }
                    state.garments[otherID] = other
                }
            }
            if !g.uids.contains(uid) { g.uids.append(uid) }
            state.unknownTags[uid] = nil
            state.garments[id] = g

        case "garment/set_location":
            guard let id, var g = state.garments[id], let loc = p["location"]?.stringValue else { return }
            if Station.isCloset(loc) {
                g.state = GarmentState.putAway.rawValue
                g.location = loc
            } else {
                g.state = loc
                g.location = Station.laundry
            }
            g.lastSeen = LastSeen(time: HADate.string(now), station: nil)
            g.missing = false
            state.garments[id] = g

        case "tap":
            guard let action = p["action"]?.stringValue, let uid = p["uid"]?.stringValue,
                  var g = state.garments.values.first(where: { $0.uids.contains(uid) }) else { return }
            let tapAction = TapAction(id: action)
            let station = "phone:\(p["device_name"]?.stringValue ?? "phone")"
            switch tapAction.kind {
            case "put_away":
                g.state = GarmentState.putAway.rawValue
                g.location = tapAction.target
            case "in_wash":
                g.state = GarmentState.inWash.rawValue
                g.location = Station.laundry
            case "drying":
                g.state = GarmentState.drying.rawValue
                g.location = Station.laundry
            // v0.3.0 phone wear actions.
            case "wore":
                if g.wornSince == nil || !(g.v3.out?.wearLogged ?? false) { g.wearCount += 1 }
                g.lastWorn = HADate.string(now)
                g.wornSince = g.lastWorn
                if g.isOut { g.v3.out?.wearLogged = true }
                state.garments[g.id] = g
                return
            case "wearing", "out":
                let pile = tapAction.kind == "out"
                let fromCloset = !g.isOut
                g.state = GarmentState.wearing.rawValue
                g.location = nil
                g.v3.out = OutInfo(since: g.v3.out?.since ?? HADate.string(now), pile: pile,
                                   wearLogged: (g.v3.out?.wearLogged ?? false) || (pile && fromCloset))
                if pile, fromCloset {
                    g.wearCount += 1
                    g.lastWorn = HADate.string(now)
                }
            default: return
            }
            let time = HADate.string(now)
            g.lastSeen = LastSeen(time: time, station: station)
            g.missing = false
            g.recentTaps = Array((g.recentTaps + [RecentTap(time: time, station: station, event: tapAction.kind)]).suffix(10))
            state.garments[g.id] = g

        case "reassign":
            let field = p["field"]?.stringValue
            let to = p["to"]?.stringValue ?? ""
            for gid in command.garmentIDs {
                guard var g = state.garments[gid] else { continue }
                if field == ZoneType.washBin { g.washBin = to } else { g.dryType = to }
                state.garments[gid] = g
            }

        case "garment/set_field":
            let field = p["field"]?.stringValue ?? ""
            let value = p["value"] ?? .null
            for gid in command.garmentIDs {
                guard var g = state.garments[gid] else { continue }
                setField(&g, field, value)
                state.garments[gid] = g
            }

        case "garment/wardrobe":
            guard let id, var g = state.garments[id] else { return }
            if p["brand"] != nil { g.brand = p["brand"]?.stringValue }
            if let v = p["size"] { g.size = v.isNull ? nil : try? v.decode(GarmentSize.self) }
            if let v = p["purchase"] { g.purchase = v.isNull ? nil : try? v.decode(PurchaseInfo.self) }
            if let v = p["wear_for"]?.stringValue { g.wearFor = v }
            if let v = p["uniform"]?.boolValue { g.uniform = v }
            state.garments[id] = g

        case "garment/describe_fields":
            guard let id, var g = state.garments[id] else { return }
            for (field, value) in p["fields"]?.objectValue ?? [:] { setField(&g, field, value) }
            state.garments[id] = g

        case "garment/reset_field":
            guard let id, var g = state.garments[id], let field = p["field"]?.stringValue else { return }
            var d = g.description ?? GarmentDescription()
            d.set(field, g.descriptionAI[field] ?? .null)
            g.description = d
            g.descriptionProvenance[field] = "ai"
            state.garments[id] = g

        case "photo/remove":
            guard let id, var g = state.garments[id], let photo = p["photo"]?.stringValue else { return }
            g.photos.removeAll { $0 == photo }
            g.photoURLs?.removeAll { $0.name == photo }
            state.garments[id] = g

        case "photo/reorder":
            guard let id, var g = state.garments[id] else { return }
            let order = p["photos"]?.arrayValue?.compactMap(\.stringValue) ?? []
            guard Set(order) == Set(g.photos) else { return }
            g.photos = order
            if let urls = g.photoURLs {
                g.photoURLs = order.compactMap { name in urls.first { $0.name == name } }
            }
            state.garments[id] = g

        case "photo/upload_local":
            // Queued multipart upload: show the local JPEG until the server has it.
            guard let id, var g = state.garments[id], let file = p["file"]?.stringValue else { return }
            let name = "local-\(file)"
            guard !g.photos.contains(name) else { return }
            g.photos.append(name)
            if let url = photoURL(file) {
                g.photoURLs = (g.photoURLs ?? []) + [PhotoURL(name: name, full: url.absoluteString, thumb: url.absoluteString)]
            }
            state.garments[id] = g

        case "unknown/dismiss":
            if let uid = p["uid"]?.stringValue { state.unknownTags[uid] = nil }

        case "purchases/dismiss":
            guard let cid = command.cardID, var card = state.cards[cid] else { return }
            card.status = p["not_clothing"]?.boolValue == true ? "not_clothing" : "dismissed"
            card.statusChanged = HADate.string(now)
            state.cards[cid] = card

        case "purchases/restore":
            guard let cid = command.cardID, var card = state.cards[cid] else { return }
            card.status = "new"
            state.cards[cid] = card

        case "purchases/match":
            guard let cid = command.cardID, var card = state.cards[cid] else { return }
            card.status = "matched"
            card.garmentID = id
            state.cards[cid] = card
            if let id, var g = state.garments[id] {
                g.brand = g.brand ?? card.brand
                g.purchase = PurchaseInfo(store: card.store, purchasedOn: card.orderDate, price: card.unitPrice,
                                          currency: card.currency, productURL: card.productURL,
                                          orderRef: card.orderRef, source: "email")
                state.garments[id] = g
            }

        // v0.3.29: the review's pickers on a garment. The pickers reopen with what was saved;
        // the description and size follow when Home Assistant answers.
        case "garment/structured":
            guard let id, var g = state.garments[id], let review = p["review"],
                  let values = try? review.decode(StructuredValues.self) else { return }
            g.v3.structured = values
            var details = g.v3.labelDetails ?? GarmentLabelDetails()
            details.careSymbols = values.careSymbols
            g.v3.labelDetails = details
            state.garments[id] = g

        // v0.3.20: on the standby pile by hand ("Out, could wear again").
        case "garment/standby":
            guard let id, var g = state.garments[id] else { return }
            let stamp = HADate.string(now)
            g.v3.out = OutInfo(since: g.isOut ? (g.v3.out?.since ?? stamp) : stamp, pile: true, wearLogged: true)
            g.state = GarmentState.wearing.rawValue
            g.location = nil
            g.stateSource = "manual"
            g.stateUpdated = stamp
            state.garments[id] = g

        // v0.3.0: an out garment back to its closet or into the laundry.
        case "garment/pile_action":
            guard let id, var g = state.garments[id], g.isOut else { return }
            if p["action"]?.stringValue == "laundry" {
                g.state = GarmentState.inWash.rawValue
                g.location = g.isTagged ? Station.laundry : nil
            } else {
                g.state = GarmentState.putAway.rawValue
                // v0.3.20: where it came from, else the owner's default closet, else as before.
                let cameFrom = g.lastSeen?.station.flatMap { Station.isCloset($0) ? $0 : nil }
                let mine = g.owner.flatMap { owner in
                    state.zones.values.first { $0.type == ZoneType.closet && $0.people.contains(owner) }?.id
                }
                g.location = cameFrom ?? mine ?? (g.isTagged ? (Station.closets.first ?? Station.closet1) : nil)
            }
            g.v3.out = nil
            g.wornSince = nil
            state.garments[id] = g

        // v0.3.0: an answered or skipped question goes away (the server may ask the details next).
        case "fit/answer", "fit/skip":
            guard let id, var g = state.garments[id] else { return }
            g.v3.fitQuestion = nil
            state.garments[id] = g
        case "fit/retire_dismiss":
            guard let id, var g = state.garments[id] else { return }
            g.v3.retireSuggested = false
            state.garments[id] = g

        // v0.3.1: Keep / Store / Donate / Sell, and the status chips.
        case "garment/still_want":
            guard let id, var g = state.garments[id] else { return }
            g.v3.stillWant = nil
            switch p["choice"]?.stringValue {
            case "store": g.lifecycle = Lifecycle.stored.rawValue
            case "donate": g.lifecycle = Lifecycle.donated.rawValue; g.uids = []
            case "sell": g.lifecycle = Lifecycle.forSale.rawValue
            default: g.v3.skipCount = 0
            }
            g.v3.lifecycleChanged = HADate.string(now)
            state.garments[id] = g
        case "garment/lifecycle":
            guard let id, var g = state.garments[id], let value = p["lifecycle"]?.stringValue.flatMap(Lifecycle.init) else { return }
            g.lifecycle = value.rawValue
            if value.freesTags { g.uids = [] }
            g.v3.lifecycleChanged = HADate.string(now)
            state.garments[id] = g

        // v0.3.2: "Returned it" frees the tags.
        case "garment/returned":
            guard let id, var g = state.garments[id] else { return }
            g.lifecycle = Lifecycle.returned.rawValue
            g.uids = []
            g.v3.lifecycleChanged = HADate.string(now)
            state.garments[id] = g
        case "tryon/from_card":
            guard let cardID = command.cardID, var card = state.cards[cardID] else { return }
            card.status = "archived"
            state.cards[cardID] = card

        // v0.3.7 / v0.3.8: confirm care (all, or one field), with any change applied.
        case "care/confirm":
            guard let id, var g = state.garments[id] else { return }
            let fields = p["fields"]?.arrayValue?.compactMap(\.stringValue) ?? CareField.allCases.map(\.rawValue)
            if fields.contains("wash_bin"), let bin = p["wash_bin"]?.stringValue { g.washBin = bin }
            if fields.contains("dry_type"), let dry = p["dry_type"]?.stringValue { g.dryType = dry }
            var done = g.v3.careDone
            if fields.contains("wash_bin") { done.washBin = true }
            if fields.contains("dry_type") { done.dryType = true }
            g.v3.careConfirmed = done
            g.v3.careStatus = done.all ? "confirmed" : "to_confirm"
            state.garments[id] = g

        default:
            break  // server-only effects (describe, import, flash…)
        }
    }

    static func setField(_ g: inout Garment, _ field: String, _ value: JSONValue) {
        switch field {
        case "owner": g.owner = value.stringValue
        case "wear_for": g.wearFor = value.stringValue ?? "any"
        case "uniform": g.uniform = value.boolValue ?? false
        default:
            var d = g.description ?? GarmentDescription()
            d.set(field, value)
            g.description = d
            g.descriptionProvenance[field] = "user"
        }
    }
}
