import Foundation

// Laundry Hub v0.3.18 (app 1.11): the purchase review's pickers (capabilities
// `structured_review`, `review_suggestions`, `care_symbols`, `purchase_reread`;
// docs/app-api.md "Structured review, suggestions and care symbols").
//
// The server sends every choice (`data.review_vocabulary`) and validates every
// value again; the app only offers what it was sent. Nothing here is free text
// except a size "as printed".

// MARK: - Vocabulary (`data.review_vocabulary`)

/// One choice: `{value, label}`.
public struct VocabChoice: Codable, Sendable, Hashable {
    public var value: String
    public var label: String

    public init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }
}

/// An optional Fit & shape row: `{key, label, choices}`.
public struct ShapeRow: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var choices: [VocabChoice]
}

/// A kind of item: which size systems it offers (first = default), whether it
/// has a Length row, and its Fit & shape rows.
public struct ReviewKind: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var sizeSystems: [String]
    public var length: Bool
    public var shape: [ShapeRow]

    enum CodingKeys: String, CodingKey { case key, label, sizeSystems = "size_systems", length, shape }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = c.lenient(.label, key)
        sizeSystems = c.lenient(.sizeSystems, ["letter", "numeric"])
        length = c.lenient(.length, false)
        shape = c.lossy(.shape)
    }
}

public struct WidthChoice: Codable, Sendable, Hashable {
    public var value: String
    public var label: String
    public var short: String
}

public struct SizeVocabulary: Codable, Sendable, Hashable {
    public var letters: [VocabChoice]
    public var numericUS: [String]
    public var regions: [String]
    public var lengths: [VocabChoice]
    public var waist: [Int]
    public var inseam: [Int]
    public var genders: [VocabChoice]
    public var shoeSizes: [String: [String]]
    public var widths: [WidthChoice]
    /// US → UK / EU offsets: `numeric`, `womens`, `mens`.
    public var conversions: [String: [String: Double]]

    enum CodingKeys: String, CodingKey {
        case letters, numericUS = "numeric_us", regions, lengths, waist, inseam, genders
        case shoeSizes = "shoe_sizes", widths, conversions
    }
}

public struct ColorShade: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var hex: String
}

public struct ColorFamily: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var hex: String
    public var shades: [ColorShade]
}

public struct ColorVocabulary: Codable, Sendable, Hashable {
    public var max: Int
    public var families: [ColorFamily]
    public var patterns: [VocabChoice]
}

public struct MaterialGroup: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var choices: [VocabChoice]
}

public struct MaterialVocabulary: Codable, Sendable, Hashable {
    public var max: Int
    public var groups: [MaterialGroup]
}

public struct CareGroup: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var hint: String?
}

/// One care symbol. `kind`: `pick` (one per row), `add` (an add-on beside a
/// pick, such as In shade) or `never` ("Do not", which turns its row off).
public struct CareSymbol: Codable, Sendable, Hashable {
    public var code: String
    public var group: String
    public var row: String
    public var label: String
    public var word: String
    public var detail: String
    public var kind: String

    enum CodingKeys: String, CodingKey { case code, group, row, label, word, detail, kind }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        group = c.lenient(.group, "")
        row = c.lenient(.row, "")
        label = c.lenient(.label, code)
        word = c.lenient(.word, label)
        // Tags print either word for the same cycle (one bar under the tub), so show both.
        // Display only: `label`, which the server stores, stays as sent. Laundry Hub 0.3.18 sends "Gentle".
        if code == "gentle", word == "Gentle" { word = "Gentle / Delicate" }
        detail = c.lenient(.detail, "")
        kind = c.lenient(.kind, "pick")
    }
}

public struct CareVocabulary: Codable, Sendable, Hashable {
    public var groups: [CareGroup]
    public var symbols: [CareSymbol]
    /// More codes a pick turns off (hand wash → the machine cycles).
    public var turnsOff: [String: [String]]

    enum CodingKeys: String, CodingKey { case groups, symbols, turnsOff = "turns_off" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = c.lossy(.groups)
        symbols = c.lossy(.symbols)
        turnsOff = c.lenient(.turnsOff, [:])
    }
}

public struct ReviewVocabulary: Codable, Sendable, Hashable {
    public var version: Int
    public var kinds: [ReviewKind]
    public var size: SizeVocabulary
    public var colors: ColorVocabulary
    public var materials: MaterialVocabulary
    public var care: CareVocabulary

    enum CodingKeys: String, CodingKey { case version, kinds, size, colors, materials, care }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenient(.version, 1)
        kinds = c.lossy(.kinds)
        size = try c.decode(SizeVocabulary.self, forKey: .size)
        colors = try c.decode(ColorVocabulary.self, forKey: .colors)
        materials = try c.decode(MaterialVocabulary.self, forKey: .materials)
        care = try c.decode(CareVocabulary.self, forKey: .care)
    }

    public func kind(_ key: String?) -> ReviewKind? { kinds.first { $0.key == key } }
    public func family(_ key: String?) -> ColorFamily? { colors.families.first { $0.key == key } }
    public func symbol(_ code: String) -> CareSymbol? { care.symbols.first { $0.code == code } }

    public func materialLabel(_ value: String) -> String {
        materials.groups.flatMap(\.choices).first { $0.value == value }?.label ?? value.capitalized
    }

    /// The size systems offered for a kind, with "as printed" always last.
    public func sizeSystems(for kind: String?) -> [String] {
        var systems = self.kind(kind)?.sizeSystems ?? ["letter", "numeric"]
        if !systems.contains("other") { systems.append("other") }
        return systems
    }

    /// Number sizes in a country (US as sent; UK and EU by the server's offsets).
    public func numericSizes(region: String) -> [String] {
        guard region != "US", let add = size.conversions["numeric"]?[region] else { return size.numericUS }
        return size.numericUS.filter { $0 != "00" }.compactMap { Double($0).map { Self.number($0 + add) } }
    }

    /// Shoe sizes for a gender in a country (kids' shoes are US only).
    public func shoeSizes(gender: String, region: String) -> [String] {
        let us = size.shoeSizes[gender] ?? []
        guard region != "US", gender != "kids", let add = size.conversions[gender]?[region] else { return us }
        var seen = Set<String>()
        return us.compactMap { Double($0) }.compactMap { value in
            let converted = (value + add) * 2
            let text = Self.number(converted.rounded() / 2)
            return value + add > 0 && seen.insert(text).inserted ? text : nil
        }
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%g", value)
    }

    /// What a size looks like in words: "XL Tall", "18 UK", "32 × 30", "Women's 8.5 W".
    public func sizeLabel(_ value: ReviewSize?) -> String {
        guard let s = value else { return "" }
        switch s.system {
        case "waist-inseam":
            guard let waist = s.waist, let inseam = s.inseam else { return "" }
            return "\(waist) × \(inseam)"
        case "one-size":
            return "One size"
        case "shoe":
            guard let label = s.label, !label.isEmpty else { return "" }
            let gender = size.genders.first { $0.value == (s.gender ?? "womens") }?.label
            let width = size.widths.first { $0.value == s.width }?.short
            let region = s.region.flatMap { $0 == "US" ? nil : $0 }
            return [gender, label, region, width].compactMap { $0 }.joined(separator: " ")
        default:
            guard var label = s.label, !label.isEmpty else { return "" }
            if s.system == "numeric", let region = s.region, region != "US" { label += " \(region)" }
            if let length = s.length, length != "regular" { label += " \(length.capitalized)" }
            return label
        }
    }

    // MARK: Care rules

    /// Codes the picked ones turn off: the rest of a "Do not" symbol's row, and
    /// `turns_off` (hand wash turns off the machine cycles).
    public func turnedOff(_ picked: [String]) -> Set<String> {
        var off = Set<String>()
        for code in picked {
            off.formUnion(care.turnsOff[code] ?? [])
            if let symbol = symbol(code), symbol.kind == "never" {
                for other in care.symbols where other.row == symbol.row && other.code != code { off.insert(other.code) }
            }
        }
        return off
    }

    /// Tapping a symbol: off again if picked; else it replaces the other pick in
    /// its row (add-ons sit beside it) and drops whatever it turns off.
    public func toggleCare(_ code: String, in picked: [String]) -> [String] {
        guard let symbol = symbol(code) else { return picked }
        var codes = picked
        if codes.contains(code) {
            codes.removeAll { $0 == code }
        } else {
            if symbol.kind != "add" {
                codes.removeAll { other in
                    guard let o = self.symbol(other) else { return true }
                    return o.row == symbol.row && o.kind != "add"
                }
            }
            codes.append(code)
            let off = turnedOff(codes)
            codes.removeAll { $0 != code && off.contains($0) }
        }
        let order = care.symbols.map(\.code)
        return codes.sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
    }

    // MARK: Color from a picture

    /// The nearest core color or shade to an average picture color (CIE Lab).
    /// Multicolor and metallic are never guessed.
    public func nearestColor(red: Double, green: Double, blue: Double) -> ColorMatch? {
        let lab = Self.lab(red, green, blue)
        var best: (distance: Double, match: ColorMatch)?
        for family in colors.families where family.key != "multicolour" && family.key != "metallic" {
            let candidates = [(nil as ColorShade?, family.hex)] + family.shades.map { ($0 as ColorShade?, $0.hex) }
            for (shade, hex) in candidates {
                guard let rgb = Self.rgb(hex) else { continue }
                let other = Self.lab(rgb.0, rgb.1, rgb.2)
                let d = pow(lab.0 - other.0, 2) + pow(lab.1 - other.1, 2) + pow(lab.2 - other.2, 2)
                if best == nil || d < best!.distance {
                    let label = shade.map { "\(family.label) · \($0.label)" } ?? family.label
                    best = (d, ColorMatch(family: family.key, shade: shade?.key, label: label))
                }
            }
        }
        return best?.match
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let text = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard text.count == 6, let value = Int(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF))
    }

    static func lab(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func lin(_ c: Double) -> Double { let v = c / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (R, G, B) = (lin(r), lin(g), lin(b))
        func f(_ t: Double) -> Double { t > 216 / 24389 ? cbrt(t) : (24389 / 27 * t + 16) / 116 }
        let x = f((R * 0.4124 + G * 0.3576 + B * 0.1805) / 0.95047)
        let y = f(R * 0.2126 + G * 0.7152 + B * 0.0722)
        let z = f((R * 0.0193 + G * 0.1192 + B * 0.9505) / 1.08883)
        return (116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
}

/// A color matched from a picture: the family, an optional shade, and its name.
public struct ColorMatch: Sendable, Hashable {
    public var family: String
    public var shade: String?
    public var label: String
}

// MARK: - Values (`purchases/new_garment` `review`)

public struct ReviewSize: Codable, Sendable, Hashable {
    public var system: String
    public var label: String?
    public var region: String?
    public var length: String?
    public var waist: Int?
    public var inseam: Int?
    public var gender: String?
    public var width: String?

    public init(system: String, label: String? = nil, region: String? = nil, length: String? = nil,
                waist: Int? = nil, inseam: Int? = nil, gender: String? = nil, width: String? = nil) {
        self.system = system
        self.label = label
        self.region = region
        self.length = length
        self.waist = waist
        self.inseam = inseam
        self.gender = gender
        self.width = width
    }

    /// Enough to send (a label, both inches, or One size).
    public var isComplete: Bool {
        switch system {
        case "waist-inseam": waist != nil && inseam != nil
        case "one-size": true
        default: !(label ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    var json: JSONValue {
        var out: [String: JSONValue] = ["system": .string(system)]
        if let label { out["label"] = .string(label) }
        if let region { out["region"] = .string(region) }
        if let length { out["length"] = .string(length) }
        if let waist { out["waist"] = .number(Double(waist)) }
        if let inseam { out["inseam"] = .number(Double(inseam)) }
        if let gender { out["gender"] = .string(gender) }
        if let width { out["width"] = .string(width) }
        return .object(out)
    }
}

public struct ReviewColor: Codable, Sendable, Hashable {
    public var family: String
    public var shade: String?
    /// The store's own name ("Estate Green"), kept on the garment.
    public var name: String?

    public init(family: String, shade: String? = nil, name: String? = nil) {
        self.family = family
        self.shade = shade
        self.name = name
    }
}

public struct ReviewMaterial: Codable, Sendable, Hashable {
    public var name: String
    public var percent: Int?

    public init(name: String, percent: Int? = nil) {
        self.name = name
        self.percent = percent
    }
}

/// Everything the pickers hold. Empty = not picked.
public struct StructuredValues: Codable, Sendable, Hashable {
    public var kind: String?
    public var size: ReviewSize?
    public var colors: [ReviewColor] = []
    public var pattern: String?
    public var materials: [ReviewMaterial] = []
    public var shape: [String: String] = [:]
    public var careSymbols: [String] = []

    public init(kind: String? = nil, size: ReviewSize? = nil, colors: [ReviewColor] = [], pattern: String? = nil,
                materials: [ReviewMaterial] = [], shape: [String: String] = [:], careSymbols: [String] = []) {
        self.kind = kind
        self.size = size
        self.colors = colors
        self.pattern = pattern
        self.materials = materials
        self.shape = shape
        self.careSymbols = careSymbols
    }

    enum CodingKeys: String, CodingKey { case kind, size, colors, pattern, materials, shape, careSymbols = "care_symbols" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.optional(.kind)
        size = c.optional(.size)
        colors = c.lenient(.colors, [])
        pattern = c.optional(.pattern)
        materials = c.lenient(.materials, [])
        shape = c.lenient(.shape, [:])
        careSymbols = c.lenient(.careSymbols, [])
    }

    /// `review` for `purchases/new_garment`. Percentages only with `blend` on.
    public func json(blend: Bool) -> JSONValue {
        var out: [String: JSONValue] = [
            "kind": kind.map(JSONValue.string) ?? .null,
            "pattern": pattern.map(JSONValue.string) ?? .null,
            "size": size.flatMap { $0.isComplete ? $0.json : nil } ?? .null,
        ]
        out["colors"] = .array(colors.map { (c: ReviewColor) -> JSONValue in
            JSONValue.object(["family": .string(c.family), "shade": c.shade.map(JSONValue.string) ?? .null,
                              "name": c.name.map(JSONValue.string) ?? .null])
        })
        out["materials"] = .array(materials.map { (m: ReviewMaterial) -> JSONValue in
            let percent: Int? = blend ? m.percent : nil
            return JSONValue.object(["name": .string(m.name),
                                     "percent": percent.map { JSONValue.number(Double($0)) } ?? .null])
        })
        out["shape"] = .object(shape.mapValues(JSONValue.string))
        out["care_symbols"] = .array(careSymbols.map(JSONValue.string))
        return .object(out)
    }

    /// Blend percentages add up to this.
    public var blendTotal: Int { materials.reduce(0) { $0 + ($1.percent ?? 0) } }
}

// MARK: - The card's `review_structured`

/// A prefilled value and where it came from (`email`, `name`, ...).
public struct Sourced<T: Codable & Sendable & Hashable>: Codable, Sendable, Hashable {
    public var value: T
    public var source: String?

    public init(_ value: T, source: String? = nil) {
        self.value = value
        self.source = source
    }
}

public struct StructuredPrefill: Codable, Sendable, Hashable {
    public var kind: Sourced<String>?
    public var size: Sourced<ReviewSize>?
    public var colors: Sourced<[ReviewColor]>?
    public var materials: Sourced<[ReviewMaterial]>?
    public var shape: Sourced<[String: String]>?
    public var careSymbols: Sourced<[String]>?

    public init() {}

    enum CodingKeys: String, CodingKey { case kind, size, colors, materials, shape, careSymbols = "care_symbols" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.optional(.kind)
        size = c.optional(.size)
        colors = c.optional(.colors)
        materials = c.optional(.materials)
        shape = c.optional(.shape)
        careSymbols = c.optional(.careSymbols)
    }

    /// The values to start from, and each field's source.
    public var start: (values: StructuredValues, sources: [String: String]) {
        let values = StructuredValues(kind: kind?.value, size: size?.value, colors: colors?.value ?? [],
                                      materials: materials?.value ?? [], shape: shape?.value ?? [:],
                                      careSymbols: careSymbols?.value ?? [])
        var sources: [String: String] = [:]
        if let s = kind?.source { sources["kind"] = s }
        if let s = size?.source { sources["size"] = s }
        if let s = colors?.source { sources["colors"] = s }
        if let s = materials?.source { sources["materials"] = s }
        if let s = shape?.source { sources["shape"] = s }
        if let s = careSymbols?.source { sources["care_symbols"] = s }
        return (values, sources)
    }
}

public struct SizeSuggestion: Codable, Sendable, Hashable {
    public var label: String
    public var value: ReviewSize

    public init(label: String, value: ReviewSize) {
        self.label = label
        self.value = value
    }
}

/// Tap-to-use suggestions from the owner's closet (same kind and brand first).
public struct ReviewOptions: Codable, Sendable, Hashable {
    public var brand: [String] = []
    public var size: [SizeSuggestion] = []
    public var colors: [ReviewColor] = []
    public var materials: [String] = []
    public var basis: String?

    public init() {}

    enum CodingKeys: String, CodingKey { case brand, size, colors, materials, basis }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brand = c.lenient(.brand, [])
        size = c.lossy(.size)
        colors = c.lossy(.colors)
        materials = c.lenient(.materials, [])
        basis = c.optional(.basis)
    }
}

/// `review_structured` on a purchase card.
public struct ReviewStructured: Codable, Sendable, Hashable {
    public var values: StructuredPrefill
    public var options: ReviewOptions

    public init(values: StructuredPrefill = StructuredPrefill(), options: ReviewOptions = ReviewOptions()) {
        self.values = values
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case values, options }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        values = c.lenient(.values, StructuredPrefill())
        options = c.lenient(.options, ReviewOptions())
    }
}

public extension LaundryCommand {
    /// 0.3.18 `purchase_reread`: read these cards' emails again and fill empty fields (admins).
    static func purchaseReread(_ cards: [String]) -> LaundryCommand {
        .init("purchases/reread", ["card_ids": .array(cards.map(JSONValue.string))])
    }
}
