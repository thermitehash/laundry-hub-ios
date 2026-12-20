import Foundation

/// Wardrobe vocabulary. The server sends it in `data.taxonomy`
/// (taxonomy.vocabulary()); the static copy mirrors taxonomy.py v1 and is only
/// a fallback for labels and colour swatches.
public struct Taxonomy: Codable, Sendable, Hashable {
    public var version: Int
    public var types: [String]
    public var subtypes: [String: [String]]
    public var colors: [NamedColor]
    public var pattern: [String]
    public var sleeveLength: [String]
    public var neckline: [String]
    public var length: [String]
    public var fit: [String]
    public var rise: [String]
    public var material: [String]
    public var seasons: [String]
    public var occasions: [String]
    public var wearFor: [String]
    public var sizeSystems: [String]
    public var sizeCuts: [String]
    public var lifecycles: [String]
    public var descriptionFields: [String]
    public var reviewFields: [String]
    public var reviewConfidence: Double

    enum CodingKeys: String, CodingKey {
        case version, types, subtypes, colors, pattern, sleeveLength = "sleeve_length", neckline, length
        case fit, rise, material, seasons, occasions, wearFor = "wear_for", sizeSystems = "size_systems"
        case sizeCuts = "size_cuts", lifecycles, descriptionFields = "description_fields"
        case reviewFields = "review_fields", reviewConfidence = "review_confidence"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Taxonomy.standard
        version = c.lenient(.version, d.version)
        types = c.lenient(.types, d.types)
        subtypes = c.lenient(.subtypes, d.subtypes)
        colors = c.lenient(.colors, d.colors)
        pattern = c.lenient(.pattern, d.pattern)
        sleeveLength = c.lenient(.sleeveLength, d.sleeveLength)
        neckline = c.lenient(.neckline, d.neckline)
        length = c.lenient(.length, d.length)
        fit = c.lenient(.fit, d.fit)
        rise = c.lenient(.rise, d.rise)
        material = c.lenient(.material, d.material)
        seasons = c.lenient(.seasons, d.seasons)
        occasions = c.lenient(.occasions, d.occasions)
        wearFor = c.lenient(.wearFor, d.wearFor)
        sizeSystems = c.lenient(.sizeSystems, d.sizeSystems)
        sizeCuts = c.lenient(.sizeCuts, d.sizeCuts)
        lifecycles = c.lenient(.lifecycles, d.lifecycles)
        descriptionFields = c.lenient(.descriptionFields, d.descriptionFields)
        reviewFields = c.lenient(.reviewFields, d.reviewFields)
        reviewConfidence = c.lenient(.reviewConfidence, d.reviewConfidence)
    }

    init(
        version: Int, types: [String], subtypes: [String: [String]], colors: [NamedColor],
        pattern: [String], sleeveLength: [String], neckline: [String], length: [String], fit: [String],
        rise: [String], material: [String], seasons: [String], occasions: [String], wearFor: [String],
        sizeSystems: [String], sizeCuts: [String], lifecycles: [String], descriptionFields: [String],
        reviewFields: [String], reviewConfidence: Double
    ) {
        self.version = version
        self.types = types
        self.subtypes = subtypes
        self.colors = colors
        self.pattern = pattern
        self.sleeveLength = sleeveLength
        self.neckline = neckline
        self.length = length
        self.fit = fit
        self.rise = rise
        self.material = material
        self.seasons = seasons
        self.occasions = occasions
        self.wearFor = wearFor
        self.sizeSystems = sizeSystems
        self.sizeCuts = sizeCuts
        self.lifecycles = lifecycles
        self.descriptionFields = descriptionFields
        self.reviewFields = reviewFields
        self.reviewConfidence = reviewConfidence
    }

    /// Options for an enum or list field ("subtype" = every subtype of `types`).
    public func options(_ field: String, types selectedTypes: [String] = []) -> [String] {
        switch field {
        case "type": types
        case "subtype":
            selectedTypes.isEmpty
                ? Taxonomy.uniqued(self.types.flatMap { subtypes[$0] ?? [] })
                : Taxonomy.uniqued(selectedTypes.flatMap { subtypes[$0] ?? [] })
        case "colors": colors.map(\.name)
        case "pattern": pattern
        case "sleeve_length": sleeveLength
        case "neckline": neckline
        case "length": length
        case "fit": fit
        case "rise": rise
        case "material": material
        case "seasons": seasons
        case "occasions": occasions
        case "wear_for": wearFor
        case "formality", "warmth": ["1", "2", "3", "4", "5"]
        default: []
        }
    }

    public func hex(_ color: String) -> String {
        colors.first(where: { $0.name == color })?.hex ?? Taxonomy.colorHex(color)
    }

    static func uniqued(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    // MARK: Field groups (closet.js)

    public static let enumFields = ["type", "subtype", "pattern", "sleeve_length", "neckline", "length", "fit", "rise"]
    public static let listFields = ["colors", "material", "seasons", "occasions"]
    public static let scaleFields = ["formality", "warmth"]
    /// Filter sheet facets, in panel order.
    public static let facets = [
        "type", "subtype", "colors", "sleeve_length", "neckline", "length", "fit", "rise", "material",
        "pattern", "seasons", "occasions", "wear_for", "uniform", "size",
    ]
    /// Bulk "Set field…" choices.
    public static let bulkSetFields = [
        "wear_for", "uniform", "type", "subtype", "colors", "pattern", "sleeve_length", "neckline",
        "length", "fit", "rise", "material", "formality", "warmth", "seasons", "occasions",
    ]
    /// Description fields shown as chips in Garment detail.
    public static let detailFields = [
        "type", "subtype", "colors", "pattern", "sleeve_length", "neckline", "length", "fit", "rise",
        "material", "formality", "warmth", "seasons", "occasions", "style_tags", "summary",
    ]

    public static let maxItems: [String: Int] = ["colors": 3, "material": 2, "seasons": 4, "occasions": 7]

    public static func fieldLabel(_ field: String) -> String {
        [
            "type": "Type", "subtype": "Kind", "colors": "Color", "pattern": "Pattern",
            "sleeve_length": "Sleeve", "neckline": "Neckline", "length": "Length", "fit": "Fit",
            "rise": "Rise", "material": "Material", "formality": "Formality", "warmth": "Warmth",
            "seasons": "Seasons", "occasions": "Occasions", "style_tags": "Style", "summary": "Summary",
            "wear_for": "Wear for", "uniform": "Uniform", "owner": "Owner", "wash_bin": "Wash bin",
            "dry_type": "Dry type", "size": "Size",
        ][field] ?? field.capitalized
    }

    public static func wearForLabel(_ value: String, workLabel: String = "Work") -> String {
        [
            "any": "Anything", "work": workLabel, "off_duty": "Never to \(workLabel.lowercased())",
            "occasion": "Occasions", "athletic": "Athletic",
        ][value] ?? value
    }

    /// Display label for a vocabulary value.
    public static func valueLabel(_ field: String, _ value: String) -> String {
        switch field {
        case "wear_for": wearForLabel(value)
        case "uniform": value == "yes" ? "Uniform" : "Not uniform"
        case "size": value.split(separator: ":", maxSplits: 1).last.map(String.init) ?? value
        default: usWord(value.prefix(1).uppercased() + value.dropFirst())
        }
    }

    /// Labels are US English; stored keys keep the server's spelling (`grey`, `multicolour`).
    public static func usWord(_ label: String) -> String {
        label.replacingOccurrences(of: "Multicolour", with: "Multicolor")
            .replacingOccurrences(of: "multicolour", with: "multicolor")
            .replacingOccurrences(of: "Grey", with: "Gray")
            .replacingOccurrences(of: "grey", with: "gray")
            .replacingOccurrences(of: "Colour", with: "Color")
            .replacingOccurrences(of: "colour", with: "color")
    }

    public static func colorHex(_ name: String) -> String {
        standard.colors.first(where: { $0.name == name })?.hex ?? "#9E9E9E"
    }

    // MARK: Static copy of taxonomy.py (TAXONOMY_VERSION 1)

    public static let standard = Taxonomy(
        version: 1,
        types: [
            "top", "bottom", "dress", "jumpsuit", "outerwear", "activewear", "sleepwear", "loungewear",
            "swimwear", "underwear", "socks", "shoes", "accessory", "other",
        ],
        subtypes: [
            "top": [
                "t-shirt", "tank", "blouse", "button-down", "polo", "sweater", "cardigan", "hoodie",
                "sweatshirt", "turtleneck", "camisole", "bodysuit",
            ],
            "bottom": ["jeans", "trousers", "chinos", "leggings", "joggers", "shorts", "skirt"],
            "dress": [
                "shift", "wrap", "sheath", "a-line", "maxi dress", "slip", "shirt dress", "sweater dress",
                "sundress",
            ],
            "jumpsuit": ["jumpsuit", "romper", "overalls", "boilersuit"],
            "outerwear": ["jacket", "coat", "blazer", "vest", "rain shell", "fleece"],
            "activewear": [
                "sports bra", "athletic top", "athletic shorts", "athletic leggings", "track jacket",
                "track pants",
            ],
            "sleepwear": ["pajama top", "pajama bottoms", "pajama set", "nightgown", "robe"],
            "loungewear": ["lounge top", "lounge pants", "lounge set"],
            "swimwear": ["one-piece", "bikini top", "bikini bottom", "swim trunks", "rash guard", "cover-up"],
            "underwear": ["bra", "briefs", "boxers", "boxer briefs", "undershirt", "slip", "shapewear"],
            "socks": ["ankle socks", "crew socks", "knee socks", "tights", "no-show socks"],
            "shoes": ["sneakers", "boots", "flats", "heels", "sandals", "loafers", "slippers"],
            "accessory": ["hat", "scarf", "gloves", "belt", "tie", "bag", "other accessory"],
            "other": ["other"],
        ],
        colors: [
            ("black", "#1C1B19"), ("white", "#FFFFFF"), ("cream", "#F3EBD7"), ("grey", "#8C8C8C"),
            ("navy", "#1E2A5A"), ("blue", "#2F6BD8"), ("light blue", "#9CC7EA"), ("green", "#2E8B57"),
            ("olive", "#6B6B2F"), ("red", "#D32F2F"), ("burgundy", "#7B1E2E"), ("pink", "#F48FB1"),
            ("purple", "#7E57C2"), ("yellow", "#F7D046"), ("orange", "#F28C28"), ("brown", "#6D4C41"),
            ("tan", "#C9A27E"), ("beige", "#E3D3B8"), ("gold", "#C9A227"), ("silver", "#BFC5CC"),
            ("multicolour", "#9E9E9E"),
        ].map { NamedColor(name: $0.0, hex: $0.1) },
        pattern: [
            "solid", "striped", "plaid", "checked", "floral", "polka dot", "graphic", "animal", "camo",
            "geometric", "other",
        ],
        sleeveLength: ["sleeveless", "cap", "short", "elbow", "three-quarter", "long", "n/a"],
        neckline: [
            "crew", "v-neck", "scoop", "collared", "mock", "turtleneck", "boat", "square", "cowl", "hooded",
            "off-shoulder", "n/a",
        ],
        length: ["cropped", "waist", "hip", "tunic", "mini", "knee", "midi", "maxi", "ankle", "full", "n/a"],
        fit: [
            "slim", "regular", "relaxed", "oversized", "fitted", "straight", "skinny", "wide-leg", "bootcut",
            "tapered", "n/a",
        ],
        rise: ["low", "mid", "high", "n/a"],
        material: [
            "cotton", "denim", "linen", "wool", "cashmere", "silk", "satin", "polyester", "nylon", "rayon",
            "viscose", "spandex blend", "fleece", "knit", "leather", "faux leather", "suede", "corduroy",
            "velvet", "chiffon", "unknown",
        ],
        seasons: ["spring", "summer", "fall", "winter"],
        occasions: ["work", "casual", "lounge", "workout", "outdoor", "formal", "sleep"],
        wearFor: ["any", "work", "off_duty", "occasion", "athletic"],
        sizeSystems: ["letter", "numeric", "waist-inseam", "shoe-us", "shoe-eu", "one-size", "other"],
        sizeCuts: ["regular", "petite", "tall", "plus", "maternity", "n/a"],
        lifecycles: ["active", "stored", "for_sale", "sold", "donated"],
        descriptionFields: [
            "type", "subtype", "colors", "pattern", "sleeve_length", "neckline", "length", "fit", "rise",
            "material", "formality", "warmth", "seasons", "occasions", "style_tags", "summary",
        ],
        reviewFields: ["type", "subtype", "colors", "pattern", "material", "formality", "warmth", "seasons"],
        reviewConfidence: 0.7
    )
}
