import Foundation

// MARK: - Progress flow (Laundry Hub 0.3.15, capability `flow`)

/// Standby pile → Laundry bin → Drying → Closet: where a person's garments are in the
/// laundry cycle. The mapping is the server's `flow.py`, so the app and panel agree.
public enum FlowStep: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case standby, bin, drying, closet

    public var id: String { rawValue }

    /// The panel's labels (home.js `FLOW_STEPS`).
    public var label: String {
        switch self {
        case .standby: "Standby pile"
        case .bin: "Laundry bin"
        case .drying: "Drying"
        case .closet: "Closet"
        }
    }

    /// design/tokens.json `icons.flow-*.sf`.
    public var symbol: String {
        switch self {
        case .standby: "tshirt"
        case .bin: "basket"
        case .drying: "dryer"
        case .closet: "hanger"
        }
    }

    /// The garment state whose colour the panel uses for the step's icon.
    public var stateColorKey: String {
        switch self {
        case .standby: GarmentState.wearing.rawValue
        case .bin: GarmentState.inWash.rawValue
        case .drying: GarmentState.drying.rawValue
        case .closet: GarmentState.putAway.rawValue
        }
    }
}

/// `data.flow`: `{standby, bin, drying, drying_put_away, closet, untracked}` for the
/// requesting user's own garments. `drying` includes `dryingPutAway`.
public struct FlowCounts: Codable, Sendable, Hashable {
    public var standby: Int
    public var bin: Int
    public var drying: Int
    public var dryingPutAway: Int
    public var closet: Int
    public var untracked: Int
    /// v0.3.31 (`flow_wearing`): on someone right now. Not one of the steps, so not in the strip.
    public var wearing: Int

    enum CodingKeys: String, CodingKey {
        case standby, bin, drying, dryingPutAway = "drying_put_away", closet, untracked, wearing
    }

    public init(standby: Int = 0, bin: Int = 0, drying: Int = 0, dryingPutAway: Int = 0, closet: Int = 0, untracked: Int = 0,
                wearing: Int = 0) {
        self.standby = standby
        self.bin = bin
        self.drying = drying
        self.dryingPutAway = dryingPutAway
        self.closet = closet
        self.untracked = untracked
        self.wearing = wearing
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        standby = c.lenient(.standby, 0)
        bin = c.lenient(.bin, 0)
        drying = c.lenient(.drying, 0)
        dryingPutAway = c.lenient(.dryingPutAway, 0)
        closet = c.lenient(.closet, 0)
        untracked = c.lenient(.untracked, 0)
        wearing = c.lenient(.wearing, 0)
    }

    public subscript(step: FlowStep) -> Int {
        switch step {
        case .standby: standby
        case .bin: bin
        case .drying: drying
        case .closet: closet
        }
    }

    /// Counted from each garment's server-provided `flow` / `to_put_away` (flow.py's
    /// `counts` shape). Archived garments and drafts aren't counted; an active garment
    /// without a step is untracked.
    public init(garments: some Sequence<Garment>) {
        self.init()
        for g in garments {
            guard g.isActive, !g.isDraft else { continue }
            if g.isBeingWorn {
                wearing += 1
                continue
            }
            switch g.flowStep {
            case .standby: standby += 1
            case .bin: bin += 1
            case .drying: drying += 1
            case .closet: closet += 1
            case nil: untracked += 1
            }
            if g.isToPutAway { dryingPutAway += 1 }
        }
    }
}

public extension Garment {
    /// The server's flow step (`flow` on the garment, 0.3.15). The app never decides this
    /// itself: a future server mapping change can't make the app disagree. nil = untracked,
    /// archived, or a server without `flow`. Offline edits carry an optimistic value
    /// (`predictedFlow`) until the server's record arrives.
    var flowStep: FlowStep? { v3.flow.flatMap(FlowStep.init(rawValue:)) }

    /// v0.3.31 (`flow_wearing`): someone has it on right now, so it isn't on the Standby pile.
    /// The server decides; an older server never says so.
    var isBeingWorn: Bool { v3.flow == Self.wearingFlow }

    static let wearingFlow = "wearing"

    /// The server's `to_put_away` (clean at the laundry, shown under Drying).
    var isToPutAway: Bool { v3.toPutAway == true }

    /// flow.py's rules, only as a guess: for optimistic offline edits, and for the fake
    /// server that stands in for flow.py. `"untracked"` for `new`; nil when archived.
    var predictedFlow: String? {
        guard isActive, !isDraft else { return nil }
        switch state {
        case GarmentState.wearing.rawValue: return v3.out?.pile == false ? Self.wearingFlow : FlowStep.standby.rawValue
        case GarmentState.inWash.rawValue: return FlowStep.bin.rawValue
        case GarmentState.drying.rawValue: return FlowStep.drying.rawValue
        case GarmentState.putAway.rawValue: return (location == Station.laundry ? FlowStep.drying : FlowStep.closet).rawValue
        default: return "untracked"
        }
    }

    var predictedToPutAway: Bool {
        isActive && !isDraft && state == GarmentState.putAway.rawValue && location == Station.laundry
    }
}
