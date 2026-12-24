import Foundation

/// Closet filters (closet.js `matches`, `countFor`, `haystack`).
public struct ClosetFilters: Sendable, Hashable, Codable {
    public var query: String = ""
    public var owners: [String] = []
    public var locations: [String] = []
    public var bins: [String] = []
    public var needsPhoto = false
    public var needsReview = false
    public var archived = false
    /// v0.3.1: only these lifecycles (the Archived filter: donated, sold, for sale, returned, stored).
    public var lifecycles: [String] = []
    public var purchases = false
    /// The Archived chip: everything that left the active closet.
    public static var archivedOnly: ClosetFilters {
        var f = ClosetFilters()
        f.archived = true
        f.lifecycles = Lifecycle.archived.map(\.rawValue) + [Lifecycle.stored.rawValue]
        return f
    }

    /// What `owners` holds for garments without an owner (closet.js `__none`).
    public static let noOwner = "__none"

    /// "Review one by one": only garments without an owner.
    public static var withoutOwner: ClosetFilters {
        var f = ClosetFilters()
        f.owners = [noOwner]
        return f
    }

    /// v0.2.8: true = tagged only, false = no tag only, nil = both.
    public var tagged: Bool?
    /// Taxonomy facets: field → wanted values. Scale fields hold "lo-hi".
    public var tax: [String: [String]] = [:]
    /// v0.3.15: a progress-flow step from Home: only `flowOwner`'s garments in that step
    /// (closet.js: `g.owner === data.me && g.flow === f.flow`).
    public var flow: FlowStep?
    public var flowOwner: String?

    public init() {}

    public static func flow(_ step: FlowStep, owner: String?) -> ClosetFilters {
        var f = ClosetFilters()
        f.flow = step
        f.flowOwner = owner
        return f
    }

    public static func location(_ key: LocationKey) -> ClosetFilters {
        var f = ClosetFilters()
        f.locations = [key.rawValue]
        return f
    }

    /// v0.3.19: one closet by id (added closets have no `LocationKey`).
    public static func closet(_ id: String) -> ClosetFilters {
        var f = ClosetFilters()
        f.locations = [id]
        return f
    }

    public static func bin(_ id: String) -> ClosetFilters {
        var f = ClosetFilters()
        f.locations = [LocationKey.inWash.rawValue]
        f.bins = [id]
        return f
    }

    public var activeTaxCount: Int { tax.values.filter { !$0.isEmpty }.count }

    public var isEmpty: Bool {
        query.isEmpty && owners.isEmpty && locations.isEmpty && bins.isEmpty && !needsPhoto && !needsReview
            && !archived && lifecycles.isEmpty && tax.isEmpty && flow == nil
    }

    public func range(_ field: String) -> ClosedRange<Int>? {
        guard let raw = tax[field]?.first else { return nil }
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return min(parts[0], parts[1])...max(parts[0], parts[1])
    }

    public mutating func setRange(_ field: String, _ range: ClosedRange<Int>?) {
        if let range, range != 1...5 { tax[field] = ["\(range.lowerBound)-\(range.upperBound)"] } else {
            tax[field] = nil
        }
    }

    public mutating func toggle(_ field: String, _ value: String) {
        switch field {
        case "owner": owners.toggle(value)
        case "location": locations.toggle(value)
        case "bin": bins.toggle(value)
        default:
            var list = tax[field] ?? []
            list.toggle(value)
            tax[field] = list.isEmpty ? nil : list
            if field == "type", tax["type"] == nil { tax["subtype"] = nil }
        }
    }

    public func isOn(_ field: String, _ value: String) -> Bool {
        switch field {
        case "owner": owners.contains(value)
        case "location": locations.contains(value)
        case "bin": bins.contains(value)
        default: tax[field]?.contains(value) ?? false
        }
    }
}

extension Array where Element == String {
    mutating func toggle(_ value: String) {
        if let index = firstIndex(of: value) { remove(at: index) } else { append(value) }
    }
}

public struct ClosetQuery: Sendable {
    public var garments: [Garment]
    public var zoneName: @Sendable (String) -> String
    public var personName: @Sendable (String?) -> String

    public init(garments: [Garment], zoneName: @escaping @Sendable (String) -> String = { $0 },
                personName: @escaping @Sendable (String?) -> String = { $0 ?? "" }) {
        self.garments = garments
        self.zoneName = zoneName
        self.personName = personName
    }

    /// Facet values of a garment (wardrobe facets plus wear_for, uniform, size).
    public static func values(_ g: Garment, _ field: String) -> [String] {
        switch field {
        case "wear_for": [g.wearFor]
        case "uniform": [g.uniform ? "yes" : "no"]
        case "size":
            if let label = g.size?.label, !label.isEmpty { ["\(g.size?.system ?? "other"):\(label)"] } else { [] }
        default: g.description?.values(field) ?? []
        }
    }

    func haystack(_ g: Garment) -> String {
        var parts: [String] = [g.name, g.notes] + g.uids
        parts += [g.brand, g.size?.label, g.purchase?.store].compactMap { $0 }
        parts += [personName(g.owner), zoneName(g.washBin), g.placeLabel]
        if let d = g.description {
            for field in Taxonomy.detailFields { parts += d.values(field) }
            if let sleeve = d.sleeveLength { parts.append("\(sleeve) sleeve") }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ").lowercased()
    }

    /// closet.js `matches`, optionally ignoring one facet (for chip counts).
    public func matches(_ g: Garment, _ f: ClosetFilters, skip: String? = nil) -> Bool {
        if !f.archived, f.lifecycles.isEmpty, !g.isActive { return false }
        if !f.lifecycles.isEmpty, !f.lifecycles.contains(g.lifecycle) { return false }
        if let step = f.flow, g.owner == nil || g.owner != f.flowOwner || g.flowStep != step { return false }
        if skip != "owner", !f.owners.isEmpty, !f.owners.contains(g.owner ?? ClosetFilters.noOwner) { return false }
        if skip != "location", !f.locations.isEmpty {
            var keys = [g.placeKey]
            if g.missing { keys.append(LocationKey.missing.rawValue) }
            if !f.locations.contains(where: keys.contains) { return false }
        }
        if skip != "bin", !f.bins.isEmpty, !f.bins.contains(g.washBin) { return false }
        if f.needsPhoto, !g.photos.isEmpty { return false }
        if f.needsReview, !g.needsReview { return false }
        if let tagged = f.tagged, g.isTagged != tagged { return false }
        for (field, wanted) in f.tax where field != skip && !wanted.isEmpty {
            if Taxonomy.scaleFields.contains(field) {
                guard let range = f.range(field), let value = g.description?.scale(field),
                      range.contains(value) else { return false }
            } else if !Self.values(g, field).contains(where: wanted.contains) {
                return false
            }
        }
        let words = f.query.lowercased().split(whereSeparator: \.isWhitespace)
        if !words.isEmpty {
            let text = haystack(g)
            if !words.allSatisfy({ text.contains($0) }) { return false }
        }
        return true
    }

    public func filtered(_ f: ClosetFilters) -> [Garment] {
        garments.filter { matches($0, f) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// closet.js `countFor`.
    public func count(_ field: String, _ value: String, _ f: ClosetFilters) -> Int {
        garments.filter { g in
            guard matches(g, f, skip: field) else { return false }
            switch field {
            case "owner": return (g.owner ?? ClosetFilters.noOwner) == value
            case "location": return g.placeKey == value || (value == "missing" && g.missing)
            case "bin": return g.washBin == value
            default: return Self.values(g, field).contains(value)
            }
        }.count
    }

    /// Options for a facet in the filter sheet, with counts, hiding zero-count
    /// values that aren't selected.
    public func facetOptions(_ field: String, taxonomy: Taxonomy, _ f: ClosetFilters) -> [(value: String, count: Int)] {
        let options: [String]
        switch field {
        case "uniform": options = ["yes", "no"]
        case "size": options = Array(Set(garments.flatMap { Self.values($0, "size") })).sorted()
        case "subtype": options = taxonomy.options("subtype", types: f.tax["type"] ?? [])
        default: options = taxonomy.options(field)
        }
        return options.map { ($0, count(field, $0, f)) }.filter { $0.count > 0 || f.isOn(field, $0.value) }
    }
}
