import Foundation

// v0.3.7 care suggestions and v0.3.8 washer settings, the washer link and loads
// (docs/app-api.md "Care suggestions" and "Washer settings, the washer and loads").
// v0.3.9 fields (pause/resume, the washer-gone fallback) are optional and only
// shown when the server sends them; see docs/server-contract-v0.3.md.

// MARK: - Care (0.3.7, 0.3.8 `care_fields`)

/// `care_suggestion`: what Laundry Hub suggests for a garment whose care isn't confirmed.
public struct CareSuggestion: Codable, Sendable, Hashable {
    public var washBin: String?
    public var dryType: String?
    public var confidence: Double?
    /// rule | ai | local | default
    public var source: String?
    public var reasons: [String]
    /// "Darks · Hang rod"
    public var label: String
    /// The first laundry tap already asked "… — right?".
    public var asked: Bool
    /// 0.3.7: the bin before a phone tap answered it (what Undo puts back).
    public var undoBin: String?

    public init(washBin: String? = nil, dryType: String? = nil, confidence: Double? = nil, source: String? = nil,
                reasons: [String] = [], label: String = "", asked: Bool = false, undoBin: String? = nil) {
        self.washBin = washBin
        self.dryType = dryType
        self.confidence = confidence
        self.source = source
        self.reasons = reasons
        self.label = label
        self.asked = asked
        self.undoBin = undoBin
    }

    enum CodingKeys: String, CodingKey {
        case washBin = "wash_bin", dryType = "dry_type", confidence, source, reasons, label, asked, undoBin = "undo_bin"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        washBin = c.optional(.washBin)
        dryType = c.optional(.dryType)
        confidence = c.optional(.confidence)
        source = c.optional(.source)
        reasons = c.lenient(.reasons, [])
        label = c.lenient(.label, "")
        asked = c.lenient(.asked, false)
        undoBin = c.optional(.undoBin)
    }

    /// The server's "sure" line: `accept_high` and "Accept" confirm at or above it.
    public static let high = 0.75
    public var isSure: Bool { (confidence ?? 0) >= Self.high }

    /// detail.js: "Suggested by your care rule · 82% sure · red, cotton".
    public var detailText: String {
        var text = "Suggested"
        switch source {
        case "rule": text += " by your care rule"
        case "ai": text += " by AI"
        default: break
        }
        if let confidence { text += " · \(Int((confidence * 100).rounded()))% sure" }
        if !reasons.isEmpty { text += " · " + reasons.joined(separator: ", ") }
        return text
    }

    /// closet.js bulk row: "Suggested: Darks · Hang rod · 82% sure · your rule".
    public var rowText: String {
        var text = "Suggested: \(label)"
        if let confidence { text += " · \(Int((confidence * 100).rounded()))% sure" }
        if source == "rule" { text += " · your rule" }
        return text
    }
}

/// `care_confirmed` (0.3.8): wash bin and dry type are confirmed one at a time.
public struct CareConfirmed: Codable, Sendable, Hashable {
    public var washBin: Bool
    public var dryType: Bool

    public init(washBin: Bool = true, dryType: Bool = true) {
        self.washBin = washBin
        self.dryType = dryType
    }

    enum CodingKeys: String, CodingKey { case washBin = "wash_bin", dryType = "dry_type" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        washBin = c.lenient(.washBin, true)
        dryType = c.lenient(.dryType, true)
    }

    public static let none = CareConfirmed(washBin: false, dryType: false)
    public var all: Bool { washBin && dryType }
}

/// The two care fields, as `care/confirm` `fields` names them.
public enum CareField: String, Sendable, CaseIterable, Identifiable {
    case washBin = "wash_bin", dryType = "dry_type"
    public var id: String { rawValue }
    public var label: String { self == .washBin ? "Wash bin" : "Dry type" }
}

/// `care/rules`: a learned correction, household-wide.
public struct CareRule: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var washBin: String?
    public var dryType: String?
    public var uses: Int
    public var example: String?
    /// "red cotton t-shirt → Reds · Hang rod"
    public var text: String

    public init(id: String, washBin: String? = nil, dryType: String? = nil, uses: Int = 1, example: String? = nil, text: String) {
        self.id = id
        self.washBin = washBin
        self.dryType = dryType
        self.uses = uses
        self.example = example
        self.text = text
    }

    enum CodingKeys: String, CodingKey { case id, washBin = "wash_bin", dryType = "dry_type", uses, example, text }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        washBin = c.optional(.washBin)
        dryType = c.optional(.dryType)
        uses = c.lenient(.uses, 1)
        example = c.optional(.example)
        text = c.lenient(.text, "")
    }
}

/// `care/bulk_confirm` answer.
public struct CareBulkResult: Codable, Sendable, Hashable {
    public var done: [String]
    public var rulesLearned: Int
    public var toConfirm: [Garment]

    enum CodingKeys: String, CodingKey { case done, rulesLearned = "rules_learned", toConfirm = "to_confirm" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        done = c.lenient(.done, [])
        rulesLearned = c.lenient(.rulesLearned, 0)
        toConfirm = c.lossy(.toConfirm)
    }
}

/// `purchases/new_garment` `care` (0.3.7).
public enum CareChoice: Sendable, Hashable {
    case accept, later
    case chosen(washBin: String?, dryType: String?)

    var json: JSONValue {
        switch self {
        case .accept: .string("accept")
        case .later: .string("later")
        case let .chosen(bin, dry):
            .object([
                "wash_bin": bin.map(JSONValue.string),
                "dry_type": dry.map(JSONValue.string),
            ].compactMapValues { $0 })
        }
    }
}

// MARK: - Washer and dryer settings (0.3.8 `wash_settings`)

/// A scale value and its label, in the panel's order (settings.js).
public struct SettingOption: Sendable, Hashable, Identifiable {
    public var value: String
    public var label: String
    public var id: String { value }
}

public enum WashScale {
    static func pairs(_ items: [(String, String)]) -> [SettingOption] { items.map { SettingOption(value: $0.0, label: $0.1) } }
    public static let temperature = pairs([("tap_cold", "Tap cold"), ("cold", "Cold"), ("warm", "Warm"), ("hot", "Hot"), ("extra_hot", "Extra hot")])
    public static let spin = pairs([("no_spin", "No spin"), ("extra_low", "Extra low"), ("low", "Low"), ("medium", "Medium"),
                                    ("high", "High"), ("extra_high", "Extra high")])
    public static let soil = pairs([("extra_light", "Extra light"), ("light", "Light"), ("normal", "Normal"), ("heavy", "Heavy"),
                                    ("extra_heavy", "Extra heavy")])
    public static let amount = pairs([("none", "None"), ("less", "Less"), ("standard", "Standard"), ("extra", "Extra")])
    public static let method = pairs([("machine", "Dry in machine"), ("hang", "Hang"), ("flat", "Lay flat"), ("drip", "Drip-dry")])
    public static let heat = pairs([("none", "No heat"), ("low", "Low"), ("medium", "Medium"), ("high", "High")])
    public static let dryness = pairs([("damp", "Damp"), ("less", "Less dry"), ("normal", "Normal dry"), ("more", "More dry"),
                                       ("very", "Very dry")])
    public static let modes = pairs([("manual", "Manual (Start load / Load done, with a timer)"), ("device", "Linked washer"),
                                     ("power", "Power sensor (smart plug)"), ("off", "Off")])

    public static func label(_ options: [SettingOption], _ value: String?) -> String {
        options.first { $0.value == value }?.label ?? (value ?? "—")
    }

    /// laundry.py `METHOD_LABEL`.
    public static func methodWord(_ method: String?) -> String {
        switch method {
        case "machine": "dry in machine"
        case "flat": "lay flat"
        case "drip": "drip-dry"
        default: "hang"
        }
    }
}

/// A wash bin's washer settings (`zone.settings` when `type == wash_bin`).
public struct WashSettings: Codable, Sendable, Hashable {
    public var cycle: String = "Normal"
    public var waterTemperature: String = "cold"
    public var spin: String = "high"
    public var soil: String = "normal"
    public var detergent: String = "standard"
    public var softener: String = "none"
    public var bubbleSoak = false
    public var extraRinse = false
    public var wrinklePrevent = false
    public var cycleMinutes = 60
    public var notes: String = ""

    public init() {}

    enum CodingKeys: String, CodingKey {
        case cycle, waterTemperature = "water_temperature", spin, soil, detergent, softener
        case bubbleSoak = "bubble_soak", extraRinse = "extra_rinse", wrinklePrevent = "wrinkle_prevent"
        case cycleMinutes = "cycle_minutes", notes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cycle = c.lenient(.cycle, "Normal")
        waterTemperature = c.lenient(.waterTemperature, "cold")
        spin = c.lenient(.spin, "high")
        soil = c.lenient(.soil, "normal")
        detergent = c.lenient(.detergent, "standard")
        softener = c.lenient(.softener, "none")
        bubbleSoak = c.lenient(.bubbleSoak, false)
        extraRinse = c.lenient(.extraRinse, false)
        wrinklePrevent = c.lenient(.wrinklePrevent, false)
        cycleMinutes = c.lenient(.cycleMinutes, 60)
        notes = c.lenient(.notes, "")
    }

    /// Only what changed, for `zone/settings` ("send only what changes").
    public func changes(from old: WashSettings) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if cycle != old.cycle { out["cycle"] = .string(cycle) }
        if waterTemperature != old.waterTemperature { out["water_temperature"] = .string(waterTemperature) }
        if spin != old.spin { out["spin"] = .string(spin) }
        if soil != old.soil { out["soil"] = .string(soil) }
        if detergent != old.detergent { out["detergent"] = .string(detergent) }
        if softener != old.softener { out["softener"] = .string(softener) }
        if bubbleSoak != old.bubbleSoak { out["bubble_soak"] = .bool(bubbleSoak) }
        if extraRinse != old.extraRinse { out["extra_rinse"] = .bool(extraRinse) }
        if wrinklePrevent != old.wrinklePrevent { out["wrinkle_prevent"] = .bool(wrinklePrevent) }
        if cycleMinutes != old.cycleMinutes { out["cycle_minutes"] = .number(Double(cycleMinutes)) }
        if notes != old.notes { out["notes"] = .string(notes) }
        return out
    }
}

/// A dry type's dryer settings (`zone.settings` when `type == dry_type`).
public struct DrySettings: Codable, Sendable, Hashable {
    public var method: String = "hang"
    public var cycle: String = ""
    public var heat: String?
    public var dryness: String?
    public var minutes: Int?
    public var instructions: String = ""

    public init(method: String = "hang") { self.method = method }

    enum CodingKeys: String, CodingKey { case method, cycle, heat, dryness, minutes, instructions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        method = c.lenient(.method, "hang")
        cycle = c.lenient(.cycle, "")
        heat = c.optional(.heat)
        dryness = c.optional(.dryness)
        minutes = c.optional(.minutes)
        instructions = c.lenient(.instructions, "")
    }

    public var isMachine: Bool { method == "machine" }

    public func changes(from old: DrySettings) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if method != old.method { out["method"] = .string(method) }
        if cycle != old.cycle { out["cycle"] = .string(cycle) }
        if heat != old.heat { out["heat"] = heat.map(JSONValue.string) ?? .null }
        if dryness != old.dryness { out["dryness"] = dryness.map(JSONValue.string) ?? .null }
        if minutes != old.minutes { out["minutes"] = minutes.map { .number(Double($0)) } ?? .null }
        if instructions != old.instructions { out["instructions"] = .string(instructions) }
        return out
    }
}

// MARK: - Load plan and loads (0.3.8 `loads`)

/// A garment in a plan or load: `{id, name, owner, dry_type, photo, photo_url, suggested}`.
public struct LoadRef: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var owner: String?
    public var dryType: String?
    public var photo: String?
    public var photoURL: String?
    /// The garment's dry type isn't confirmed yet: "(suggested)".
    public var suggested: Bool

    public init(id: String, name: String, owner: String? = nil, dryType: String? = nil, photo: String? = nil,
                photoURL: String? = nil, suggested: Bool = false) {
        self.id = id
        self.name = name
        self.owner = owner
        self.dryType = dryType
        self.photo = photo
        self.photoURL = photoURL
        self.suggested = suggested
    }

    enum CodingKeys: String, CodingKey {
        case id, name, owner, dryType = "dry_type", photo, photoURL = "photo_url", suggested
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "")
        owner = c.optional(.owner)
        dryType = c.optional(.dryType)
        photo = c.optional(.photo)
        photoURL = c.optional(.photoURL)
        suggested = c.lenient(.suggested, false)
    }
}

/// The machine-dry group: "Dry in machine: 9 (Low, Normal dry)", "Low because of the leggings".
public struct MachineGroup: Codable, Sendable, Hashable {
    public var count: Int
    public var garments: [LoadRef]
    public var heat: String?
    public var dryness: String?
    public var minutes: Int?
    public var label: String
    /// Members get "" (it names other people's garments).
    public var reason: String
    public var text: String

    public init(count: Int = 0, garments: [LoadRef] = [], heat: String? = nil, dryness: String? = nil, minutes: Int? = nil,
                label: String = "", reason: String = "", text: String = "") {
        self.count = count
        self.garments = garments
        self.heat = heat
        self.dryness = dryness
        self.minutes = minutes
        self.label = label
        self.reason = reason
        self.text = text
    }

    enum CodingKeys: String, CodingKey { case count, garments, heat, dryness, minutes, label, reason, text }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lenient(.count, 0)
        garments = c.lossy(.garments)
        heat = c.optional(.heat)
        dryness = c.optional(.dryness)
        minutes = c.optional(.minutes)
        label = c.lenient(.label, "")
        reason = c.lenient(.reason, "")
        text = c.lenient(.text, "")
    }
}

/// One air-dry group: "Hang rod (2): Hang on a hanger…".
public struct TakeOutGroup: Codable, Sendable, Hashable, Identifiable {
    public var dryType: String?
    public var name: String
    public var method: String
    public var instructions: String
    public var count: Int
    public var garments: [LoadRef]
    public var id: String { dryType ?? name }

    public init(dryType: String?, name: String, method: String, instructions: String, count: Int, garments: [LoadRef]) {
        self.dryType = dryType
        self.name = name
        self.method = method
        self.instructions = instructions
        self.count = count
        self.garments = garments
    }

    enum CodingKeys: String, CodingKey { case dryType = "dry_type", name, method, instructions, count, garments }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dryType = c.optional(.dryType)
        name = c.lenient(.name, "")
        method = c.lenient(.method, "hang")
        instructions = c.lenient(.instructions, "")
        count = c.lenient(.count, 0)
        garments = c.lossy(.garments)
    }
}

/// "Take out before drying: 3 — hang 2, lay flat 1".
public struct TakeOutPlan: Codable, Sendable, Hashable {
    public var count: Int
    public var label: String
    public var text: String
    public var groups: [TakeOutGroup]

    public init(count: Int = 0, label: String = "", text: String = "", groups: [TakeOutGroup] = []) {
        self.count = count
        self.label = label
        self.text = text
        self.groups = groups
    }

    enum CodingKeys: String, CodingKey { case count, label, text, groups }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lenient(.count, 0)
        label = c.lenient(.label, "")
        text = c.lenient(.text, "")
        groups = c.lossy(.groups)
    }
}

/// `load/plan`: the "Wash a bin" screen.
public struct LoadPlan: Codable, Sendable, Hashable {
    public var washBin: String
    public var name: String
    public var count: Int
    public var wash: WashSettings
    public var washSummary: String
    public var notes: String
    public var cycleMinutes: Int
    /// How many garments still have suggested care.
    public var suggested: Int
    public var combo: Bool
    public var machine: MachineGroup
    public var takeOut: TakeOutPlan

    public init(washBin: String, name: String, count: Int, wash: WashSettings = WashSettings(), washSummary: String = "",
                notes: String = "", cycleMinutes: Int = 60, suggested: Int = 0, combo: Bool = false,
                machine: MachineGroup = MachineGroup(), takeOut: TakeOutPlan = TakeOutPlan()) {
        self.washBin = washBin
        self.name = name
        self.count = count
        self.wash = wash
        self.washSummary = washSummary
        self.notes = notes
        self.cycleMinutes = cycleMinutes
        self.suggested = suggested
        self.combo = combo
        self.machine = machine
        self.takeOut = takeOut
    }

    enum CodingKeys: String, CodingKey {
        case washBin = "wash_bin", name, count, wash, washSummary = "wash_summary", notes, cycleMinutes = "cycle_minutes"
        case suggested, combo, machine, takeOut = "take_out"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        washBin = c.lenient(.washBin, "")
        name = c.lenient(.name, "")
        count = c.lenient(.count, 0)
        wash = c.lenient(.wash, WashSettings())
        washSummary = c.lenient(.washSummary, "")
        notes = c.lenient(.notes, "")
        cycleMinutes = c.lenient(.cycleMinutes, 60)
        suggested = c.lenient(.suggested, 0)
        combo = c.lenient(.combo, false)
        machine = c.lenient(.machine, MachineGroup())
        takeOut = c.lenient(.takeOut, TakeOutPlan())
    }

    /// home.js: "Normal · Cold · Medium spin · Detergent standard · about 60 min".
    public var settingsLine: String { "\(washSummary) · about \(cycleMinutes) min" }
}

/// `data.load.dry`.
public struct LoadDry: Codable, Sendable, Hashable {
    public var heat: String?
    public var dryness: String?
    public var minutes: Int?
    public var label: String?
    public var reason: String?

    public init(heat: String? = nil, dryness: String? = nil, minutes: Int? = nil, label: String? = nil, reason: String? = nil) {
        self.heat = heat
        self.dryness = dryness
        self.minutes = minutes
        self.label = label
        self.reason = reason
    }
}

/// A setting the server put on the washer at start: the read-back.
public struct AppliedSetting: Codable, Sendable, Hashable {
    public var role: String
    public var value: String

    public init(role: String, value: String) {
        self.role = role
        self.value = value
    }

    enum CodingKeys: String, CodingKey { case role, value }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = c.lenient(.role, "")
        if let s: String = c.optional(.value) { value = s } else if let b: Bool = c.optional(.value) { value = b ? "on" : "off" } else if let n: Double = c.optional(.value) {
            value = n.rounded() == n ? String(Int(n)) : String(n)
        } else { value = "" }
    }
}

/// What the linked washer says now (`data.washer.status`, `data.load.status`).
public struct WasherStatus: Codable, Sendable, Hashable {
    public var running: Bool?
    public var phase: String?
    public var job: String?
    public var ends: String?
    /// 0.3.9 (guessed): the washer allows remote control right now.
    public var remoteControl: Bool?
    /// 0.3.9 (guessed): the machine is paused.
    public var paused: Bool?

    public init(running: Bool? = nil, phase: String? = nil, job: String? = nil, ends: String? = nil,
                remoteControl: Bool? = nil, paused: Bool? = nil) {
        self.running = running
        self.phase = phase
        self.job = job
        self.ends = ends
        self.remoteControl = remoteControl
        self.paused = paused
    }

    enum CodingKeys: String, CodingKey { case running, phase, job, ends, remoteControl = "remote_control", paused }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = c.optional(.running)
        phase = c.optional(.phase)
        job = c.optional(.job)
        ends = c.optional(.ends)
        remoteControl = c.optional(.remoteControl)
        paused = c.optional(.paused)
    }

    /// settings.js "Now: rinse".
    public var nowText: String? { (job ?? phase).map { "Now: \($0)" } }
}

/// `data.load`: the load in progress (or just finished). One at a time.
public struct Load: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var washBin: String
    public var name: String
    /// manual | device | power
    public var mode: String
    public var combo: Bool
    /// washing | drying | done
    public var phase: String
    public var started: String?
    public var washEnds: String?
    public var ends: String?
    public var finished: String?
    public var dry: LoadDry
    public var applied: [AppliedSetting]
    public var machine: [LoadRef]
    public var takeOut: [LoadRef]
    /// Members get nil (it names other people's garments).
    public var takeOutText: String?
    /// Members: household counts, since `machine`/`take_out` hold only their own.
    public var machineCount: Int?
    public var takeOutCount: Int?
    public var status: WasherStatus?
    public var by: String?

    public init(id: String, washBin: String, name: String, mode: String = "manual", combo: Bool = false,
                phase: String = "washing", started: String? = nil, washEnds: String? = nil, ends: String? = nil,
                finished: String? = nil, dry: LoadDry = LoadDry(), applied: [AppliedSetting] = [], machine: [LoadRef] = [],
                takeOut: [LoadRef] = [], takeOutText: String? = nil, machineCount: Int? = nil, takeOutCount: Int? = nil,
                status: WasherStatus? = nil, by: String? = nil) {
        self.id = id
        self.washBin = washBin
        self.name = name
        self.mode = mode
        self.combo = combo
        self.phase = phase
        self.started = started
        self.washEnds = washEnds
        self.ends = ends
        self.finished = finished
        self.dry = dry
        self.applied = applied
        self.machine = machine
        self.takeOut = takeOut
        self.takeOutText = takeOutText
        self.machineCount = machineCount
        self.takeOutCount = takeOutCount
        self.status = status
        self.by = by
    }

    enum CodingKeys: String, CodingKey {
        case id, washBin = "wash_bin", name, mode, combo, phase, started, washEnds = "wash_ends", ends, finished, dry, applied
        case machine, takeOut = "take_out", takeOutText = "take_out_text", machineCount = "machine_count"
        case takeOutCount = "take_out_count", status, by
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id, "")
        washBin = c.lenient(.washBin, "")
        name = c.lenient(.name, "")
        mode = c.lenient(.mode, "manual")
        combo = c.lenient(.combo, false)
        phase = c.lenient(.phase, "washing")
        started = c.optional(.started)
        washEnds = c.optional(.washEnds)
        ends = c.optional(.ends)
        finished = c.optional(.finished)
        dry = c.lenient(.dry, LoadDry())
        applied = c.lossy(.applied)
        machine = c.lossy(.machine)
        takeOut = c.lossy(.takeOut)
        takeOutText = c.optional(.takeOutText)
        machineCount = c.optional(.machineCount)
        takeOutCount = c.optional(.takeOutCount)
        status = c.optional(.status)
        by = c.optional(.by)
    }

    public var isRunning: Bool { phase != "done" }
    public var machineTotal: Int { machineCount ?? machine.count }
    public var takeOutTotal: Int { takeOutCount ?? takeOut.count }

    /// home.js PHASE_LABEL.
    public var phaseLabel: String {
        switch phase {
        case "washing": "Washing"
        case "drying": "Drying"
        case "done": "Done"
        default: phase.capitalized
        }
    }

    /// home.js: "Timer" / "Power sensor" / "Following the washer", plus " · washer-dryer".
    public var modeLabel: String {
        let base = mode == "manual" ? "Timer" : mode == "power" ? "Power sensor" : "Following the washer"
        return combo ? base + " · washer-dryer" : base
    }

    /// The end the card shows: the wash phase's while washing, then the load's.
    public var shownEnd: String? { phase == "washing" ? washEnds : ends }

    /// "Dry in machine: 9 (Low, Normal dry) · Low because of the leggings".
    public var machineText: String {
        var text = "Dry in machine: \(machineTotal)"
        if let label = dry.label, !label.isEmpty { text += " (\(label))" }
        if let reason = dry.reason, !reason.isEmpty { text += " · \(reason)" }
        return text
    }

    public var takeOutLine: String {
        var text = "Take out before drying: \(takeOutTotal)"
        if let list = takeOutText, !list.isEmpty { text += " — \(list)" }
        return text
    }
}

// MARK: - The washer link (0.3.8 `washer_link`)

/// `data.washer` / `washer/config`. Members get only mode, combo, status and profile name.
public struct WasherConfig: Codable, Sendable, Hashable {
    /// manual | device | power | off
    public var mode: String
    public var deviceID: String?
    public var deviceName: String?
    public var profile: String?
    public var profileName: String?
    public var statusOnly: Bool
    public var roles: [String: String?]
    public var combo: Bool
    public var applySettings: Bool
    public var remoteStart: Bool
    public var powerEntity: String?
    public var powerThreshold: Double
    public var roleLabels: [String: String]
    public var status: WasherStatus?
    /// 0.3.9 (guessed): false once the linked washer's entities are gone; the
    /// server then follows loads in Manual mode.
    public var connected: Bool?

    public init(mode: String = "manual", deviceID: String? = nil, deviceName: String? = nil, profile: String? = nil,
                profileName: String? = nil, statusOnly: Bool = false, roles: [String: String?] = [:], combo: Bool = false,
                applySettings: Bool = true, remoteStart: Bool = false, powerEntity: String? = nil, powerThreshold: Double = 5,
                roleLabels: [String: String] = [:], status: WasherStatus? = nil, connected: Bool? = nil) {
        self.mode = mode
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.profile = profile
        self.profileName = profileName
        self.statusOnly = statusOnly
        self.roles = roles
        self.combo = combo
        self.applySettings = applySettings
        self.remoteStart = remoteStart
        self.powerEntity = powerEntity
        self.powerThreshold = powerThreshold
        self.roleLabels = roleLabels
        self.status = status
        self.connected = connected
    }

    enum CodingKeys: String, CodingKey {
        case mode, deviceID = "device_id", deviceName = "device_name", profile, profileName = "profile_name"
        case statusOnly = "status_only", roles, combo, applySettings = "apply_settings", remoteStart = "remote_start"
        case powerEntity = "power_entity", powerThreshold = "power_threshold", roleLabels = "role_labels", status, connected
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.lenient(.mode, "manual")
        deviceID = c.optional(.deviceID)
        deviceName = c.optional(.deviceName)
        profile = c.optional(.profile)
        profileName = c.optional(.profileName)
        statusOnly = c.lenient(.statusOnly, false)
        roles = c.lenient(.roles, [:])
        combo = c.lenient(.combo, false)
        applySettings = c.lenient(.applySettings, true)
        remoteStart = c.lenient(.remoteStart, false)
        powerEntity = c.optional(.powerEntity)
        powerThreshold = c.lenient(.powerThreshold, 5)
        roleLabels = c.lenient(.roleLabels, [:])
        status = c.optional(.status)
        connected = c.optional(.connected)
    }

    /// The 19 roles in the server's order (appliance.py `ROLES`).
    public static let roleOrder = [
        "machine_state", "job_state", "completion_time", "time_remaining", "progress", "power", "remote_control",
        "water_temperature", "spin", "soil", "detergent", "softener", "bubble_soak", "extra_rinse", "wrinkle_prevent",
        "dry_heat", "dry_level", "dry_time", "start",
    ]
    /// appliance.py `ROLE_LABELS`, for a server that doesn't send them.
    public static let defaultRoleLabels: [String: String] = [
        "machine_state": "Machine state", "job_state": "Job / phase", "completion_time": "Completion time",
        "time_remaining": "Time remaining", "progress": "Progress", "power": "Power (W)",
        "remote_control": "Remote control allowed", "water_temperature": "Water temperature", "spin": "Spin",
        "soil": "Soil level", "detergent": "Detergent amount", "softener": "Softener / bleach compartment",
        "bubble_soak": "Bubble soak", "extra_rinse": "Extra rinse", "wrinkle_prevent": "Wrinkle prevent",
        "dry_heat": "Dryer heat", "dry_level": "Dryness level", "dry_time": "Dry time", "start": "Start (remote start)",
    ]

    public func roleLabel(_ role: String) -> String { roleLabels[role] ?? Self.defaultRoleLabels[role] ?? role }
    public func entity(for role: String) -> String? { roles[role] ?? nil }
    public var isLinked: Bool { mode == "device" && deviceID != nil }
    /// The washer has no dryer heat/dryness entities (Heather's Samsung): the
    /// machine-dry choice is an instruction to set by hand.
    public var dryIsInstruction: Bool { !isLinked || (entity(for: "dry_heat") == nil && entity(for: "dry_level") == nil) }
    /// Remote control is on at the machine (the role's entity, or 0.3.9's status flag).
    public var remoteControlAllowed: Bool { status?.remoteControl ?? false }
    /// 0.3.9: the washer's entities disappeared; the server fell back to Manual.
    public var isDisconnected: Bool { connected == false }

    /// settings.js member line: "Washer: manual · washer-dryer".
    public var memberLine: String { "Washer: \(mode)\(combo ? " · washer-dryer" : "")" }
}

/// `washer/devices`.
public struct WasherDevice: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String?
    public var manufacturer: String?
    public var model: String?
    public var profile: String?

    public init(id: String, name: String? = nil, manufacturer: String? = nil, model: String? = nil, profile: String? = nil) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
        self.profile = profile
    }

    public var detail: String { [manufacturer, model].compactMap { $0 }.joined(separator: " ") }
}

/// `washer/detect` (nothing saved).
public struct WasherDetect: Codable, Sendable, Hashable {
    public struct Entity: Codable, Sendable, Hashable, Identifiable {
        public var entityID: String
        public var name: String
        public var id: String { entityID }

        public init(entityID: String, name: String) {
            self.entityID = entityID
            self.name = name
        }

        enum CodingKeys: String, CodingKey { case entityID = "entity_id", name }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            entityID = try c.decode(String.self, forKey: .entityID)
            name = c.lenient(.name, entityID)
        }
    }

    public var profile: String?
    public var profileName: String?
    public var statusOnly: Bool
    public var roles: [String: String?]
    public var combo: Bool
    public var device: WasherDevice?
    public var entities: [Entity]

    public init(profile: String? = nil, profileName: String? = nil, statusOnly: Bool = false, roles: [String: String?] = [:],
                combo: Bool = false, device: WasherDevice? = nil, entities: [Entity] = []) {
        self.profile = profile
        self.profileName = profileName
        self.statusOnly = statusOnly
        self.roles = roles
        self.combo = combo
        self.device = device
        self.entities = entities
    }

    enum CodingKeys: String, CodingKey {
        case profile, profileName = "profile_name", statusOnly = "status_only", roles, combo, device, entities
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = c.optional(.profile)
        profileName = c.optional(.profileName)
        statusOnly = c.lenient(.statusOnly, false)
        roles = c.lenient(.roles, [:])
        combo = c.lenient(.combo, false)
        device = c.optional(.device)
        entities = c.lossy(.entities)
    }
}
