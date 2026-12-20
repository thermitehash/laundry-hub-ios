import Foundation
import LaundryAPI

// MARK: - v0.3.18 structured review (review.py, simplified)

extension FakeHAServer {
    /// Single-brand stores: their own brand when the email prints none (stores.HOUSE_BRANDS).
    static let houseBrands: [String: String] = [
        "lands_end": "Lands' End", "old_navy": "Old Navy", "northfold": "Northfold", "gap": "Gap",
        "banana_republic": "Banana Republic", "jcrew": "J.Crew", "llbean": "L.L.Bean", "uniqlo": "Uniqlo",
    ]

    /// Words in a product name that give its kind (first match wins).
    static let kindWords: [(kind: String, words: [String])] = [
        ("shoes", ["shoe", "boot", "sneaker", "sandal", "loafer", "heel"]),
        ("socks", ["sock"]),
        ("outerwear", ["vest", "jacket", "coat", "parka", "puffer", "anorak"]),
        ("bottom", ["pant", "jean", "trouser", "short", "legging", "skirt", "chino", "jogger"]),
        ("dress", ["dress"]),
        ("top", ["shirt", "tee", "sweater", "blouse", "top", "cardigan", "hoodie", "polo", "henley", "pullover"]),
    ]

    /// Care words on a tag or in an email → symbols ("Do not" first, one per row).
    static let careWords: [(code: String, words: [String])] = [
        ("nowash", ["do not wash"]), ("nobleach", ["do not bleach", "no bleach"]),
        ("notumble", ["do not tumble"]), ("noiron", ["do not iron"]), ("nodryclean", ["do not dry clean"]),
        ("hand", ["hand wash"]), ("w30", ["wash cold", "cold water"]), ("w40", ["wash warm", "warm water"]),
        ("w50", ["wash hot", "hot water"]), ("gentle", ["gentle", "delicate"]), ("perm", ["permanent press"]),
        ("tlow", ["tumble dry low", "dry low"]), ("tmed", ["tumble dry medium", "dry medium"]),
        ("tnoheat", ["no heat"]), ("line", ["line dry", "hang dry"]), ("flat", ["dry flat", "lay flat"]),
        ("ilow", ["iron low", "cool iron"]), ("dryclean", ["dry clean only"]),
    ]

    /// `review_structured` for a waiting card: what the name and email give, and
    /// suggestions from the owner's closet. Nil before 0.3.18.
    func structuredReview(_ card: PurchaseCard, owner: String?) -> ReviewStructured? {
        guard capabilities.contains(Capability.structuredReview), let vocab = DemoVocabulary.vocabulary else { return nil }
        var values = StructuredPrefill()
        let name = card.name.lowercased()
        let kind = Self.kindWords.first { entry in entry.words.contains { name.contains($0) } }?.kind
        if let kind { values.kind = Sourced(kind, source: "name") }
        if let size = card.size?.trimmingCharacters(in: .whitespaces), !size.isEmpty {
            values.size = Sourced(Self.reviewSize(size, name: name, lengthRow: vocab.kind(kind)?.length ?? true), source: "email")
        }
        if let color = card.color, let match = Self.colorFrom(color, vocab) {
            values.colors = Sourced([match], source: "email")
        }
        let fields = card.reviewFields
        if let material = fields?["material"]?.value {
            let found = Self.materialsFrom(material, vocab)
            if !found.isEmpty { values.materials = Sourced(found, source: "email") }
        }
        if let care = fields?["care"]?.value {
            let codes = Self.careFrom(care, vocab)
            if !codes.isEmpty { values.careSymbols = Sourced(codes, source: "email") }
        }
        if name.contains("vest") || name.contains("sleeveless"),
           vocab.kind(kind)?.shape.contains(where: { $0.key == "sleeve_length" }) == true {
            values.shape = Sourced(["sleeve_length": "sleeveless"], source: "name")
        }
        var options = ReviewOptions()
        let mine = garments.values.filter { $0.owner == owner && $0.isActive }.sorted { $0.id < $1.id }
        var brands: [String] = []
        if let house = Self.houseBrands[card.storeKey ?? ""] { brands.append(house) }
        for brand in mine.compactMap(\.brand) where !brands.contains(brand) { brands.append(brand) }
        options.brand = Array(brands.prefix(6))
        var sizes: [SizeSuggestion] = []
        for label in mine.compactMap({ $0.size?.label }) where !sizes.contains(where: { $0.label == label }) {
            let norm = Self.normalizeSize(label)
            if norm.system == "letter" { sizes.append(SizeSuggestion(label: label, value: ReviewSize(system: "letter", label: label))) }
        }
        options.size = Array(sizes.prefix(4))
        var colors: [ReviewColor] = []
        for named in mine.flatMap({ $0.description?.colors ?? [] }) {
            if let c = Self.colorFrom(named.name, vocab), !colors.contains(where: { $0.family == c.family && $0.shade == c.shade }) {
                colors.append(ReviewColor(family: c.family, shade: c.shade))
            }
        }
        options.colors = Array(colors.prefix(4))
        options.basis = mine.isEmpty ? nil : "history"
        return ReviewStructured(values: values, options: options)
    }

    static func reviewSize(_ text: String, name: String, lengthRow: Bool) -> ReviewSize {
        let parts = text.lowercased().split(whereSeparator: { $0 == "x" || $0 == "×" || $0 == "/" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let waist = Int(parts[0]), let inseam = Int(parts[1]) {
            return ReviewSize(system: "waist-inseam", waist: waist, inseam: inseam)
        }
        let norm = normalizeSize(text)
        let system = norm.system == "letter" ? "letter" : norm.system == "numeric" ? "numeric" : "other"
        var size = ReviewSize(system: system, label: norm.label, region: system == "numeric" ? "US" : nil)
        if system != "other", lengthRow {
            size.length = ["tall", "petite"].first { norm.cut == $0 || name.contains($0) }
        }
        return size
    }

    /// The store's color name → a family and shade (shade names first); the name is kept.
    static func colorFrom(_ text: String, _ vocab: ReviewVocabulary) -> ReviewColor? {
        let lower = text.lowercased()
        for family in vocab.colors.families {
            if let shade = family.shades.first(where: { lower.contains($0.label.lowercased()) || lower.contains($0.key) }) {
                return ReviewColor(family: family.key, shade: shade.key, name: text)
            }
        }
        let family = vocab.colors.families.first { lower.contains($0.label.lowercased()) || lower.contains($0.key) }
        return family.map { ReviewColor(family: $0.key, name: text) }
    }

    /// "95% cotton, 5% spandex" → materials; percentages only when all have one and they add up to 100.
    static func materialsFrom(_ text: String, _ vocab: ReviewVocabulary) -> [ReviewMaterial] {
        let lower = text.lowercased()
        let choices = vocab.materials.groups.flatMap(\.choices).map(\.value)
        var found: [(index: String.Index, material: ReviewMaterial)] = []
        for value in choices {
            let word = value == "spandex blend" ? "spandex" : value
            if value == "wool", lower.contains("merino wool") { continue }  // merino is a wool
            guard let range = lower.range(of: word), !found.contains(where: { $0.material.name == value }) else { continue }
            let before = lower[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let digits = before.reversed().drop { $0 == "%" }.prefix { $0.isNumber }
            let percent = before.hasSuffix("%") ? Int(String(digits.reversed())) : nil
            found.append((range.lowerBound, ReviewMaterial(name: value, percent: percent)))
        }
        var materials = found.sorted { $0.index < $1.index }.map(\.material).prefix(vocab.materials.max).map { $0 }
        if materials.contains(where: { $0.percent == nil }) || materials.reduce(0, { $0 + ($1.percent ?? 0) }) != 100 {
            materials = materials.map { ReviewMaterial(name: $0.name) }
        }
        return materials
    }

    static func careFrom(_ text: String, _ vocab: ReviewVocabulary) -> [String] {
        var lower = text.lowercased()
        var codes: [String] = []
        for (code, words) in careWords {
            guard let word = words.first(where: { lower.contains($0) }), let symbol = vocab.symbol(code) else { continue }
            if vocab.turnedOff(codes).contains(code)
                || codes.contains(where: { vocab.symbol($0)?.row == symbol.row && symbol.kind != "add" }) { continue }
            codes = vocab.toggleCare(code, in: codes)
            lower = lower.replacingOccurrences(of: word, with: " ")
        }
        return codes
    }

    /// `purchases/new_garment` `review`: checked like the server, then saved on the garment.
    func applyReview(_ g: inout Garment, _ review: JSONValue) throws {
        guard let vocab = DemoVocabulary.vocabulary else { return }
        let values: StructuredValues
        do { values = try review.decode(StructuredValues.self) } catch {
            throw Failure(code: "invalid_review_value", message: "That review value isn't one of the choices")
        }
        func refuse(_ message: String) -> Failure { Failure(code: "invalid_review_value", message: message) }
        if let kind = values.kind, vocab.kind(kind) == nil { throw refuse("Unknown kind of item") }
        guard values.colors.count <= vocab.colors.max else { throw refuse("Pick up to \(vocab.colors.max) colors") }
        guard values.materials.count <= vocab.materials.max else { throw refuse("Pick up to \(vocab.materials.max) materials") }
        let percents = values.materials.compactMap(\.percent)
        if !percents.isEmpty, percents.count != values.materials.count || percents.reduce(0, +) != 100 {
            throw refuse("Blend percentages must add up to 100")
        }
        let off = vocab.turnedOff(values.careSymbols)
        if values.careSymbols.contains(where: { off.contains($0) || vocab.symbol($0) == nil }) {
            throw refuse("Those care symbols contradict each other")
        }
        if let size = values.size, size.isComplete {
            g.size = GarmentSize(label: vocab.sizeLabel(size), system: size.system, cut: size.length)
        }
        var description = g.description ?? GarmentDescription()
        if let kind = values.kind { description.type = kind }
        if !values.colors.isEmpty {
            description.colors = values.colors.compactMap { c in
                guard let family = vocab.family(c.family) else { return nil }
                let shade = family.shades.first { $0.key == c.shade }
                return NamedColor(name: c.name ?? shade?.label ?? family.label, hex: shade?.hex ?? family.hex)
            }
        }
        if let pattern = values.pattern { description.pattern = pattern }
        if !values.materials.isEmpty {
            description.material = values.materials.map { m in m.percent.map { "\($0)% \(m.name)" } ?? m.name }
        }
        if let v = values.shape["sleeve_length"] { description.sleeveLength = v }
        if let v = values.shape["neckline"] { description.neckline = v }
        if let v = values.shape["fit"] { description.fit = v }
        if let v = values.shape["length"] { description.length = v }
        if let v = values.shape["rise"] { description.rise = v }
        g.description = description
        if !values.careSymbols.isEmpty {
            // The care text is written from the symbols, so "Suggest for me" uses them.
            g.v3.care = values.careSymbols.compactMap { code in
                vocab.symbol(code).map { symbol in
                    let group = vocab.care.groups.first { $0.key == symbol.group }?.label ?? symbol.group
                    return "\(group): \(symbol.label)"
                }
            }.joined(separator: ". ")
        }
    }

    /// v0.3.18 commands.
    func v0318Review(_ command: LaundryCommand, user: User) throws -> JSONValue? {
        switch command.name {
        case "purchases/reread":
            try requireCapability(Capability.purchaseReread)
            try requireAdmin(user)
            let ids = command.params["card_ids"]?.arrayValue?.compactMap(\.stringValue)
            let chosen = cards.values.filter { ids?.contains($0.id) ?? $0.isWaiting }
            rereadCount += 1
            return ["cards": .number(Double(chosen.count)), "found": .number(Double(chosen.count)),
                    "messages": .number(Double(chosen.count)), "new_cards": 0, "updated_cards": 0, "error": .null]
        default:
            return nil
        }
    }
}
