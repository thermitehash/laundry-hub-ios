import Testing
@testable import LaundryAPI

@Suite("Closet search and filters")
struct ClosetQueryTests {
    static func garment(_ id: String, _ name: String, owner: String? = nil, bin: String = "darks", state: String = "put_away",
                        location: String? = "closet_1", type: String? = nil, colors: [String] = [], sleeve: String? = nil,
                        formality: Int? = nil, missing: Bool = false, photos: [String] = ["p.jpg"], review: Bool = false,
                        lifecycle: String = "active") -> Garment {
        var d = GarmentDescription()
        d.type = type
        d.colors = colors.map { NamedColor(name: $0, hex: Taxonomy.colorHex($0)) }
        d.sleeveLength = sleeve
        d.formality = formality
        return Garment(id: id, uids: ["0011223\(id)"], name: name, owner: owner, washBin: bin, dryType: "hang",
                       photos: photos, state: state, location: location, lifecycle: lifecycle, missing: missing,
                       description: d, needsReview: review)
    }

    let query = ClosetQuery(garments: [
        garment("1", "Navy cardigan", owner: "person.alex", type: "top", colors: ["navy"], sleeve: "long", formality: 3),
        garment("2", "Dark jeans", owner: "person.sam", state: "in_wash", location: "laundry", type: "bottom", colors: ["navy", "blue"]),
        garment("3", "Red tee", owner: "person.alex", bin: "reds", location: "closet_2", type: "top", colors: ["red"], sleeve: "short", formality: 1),
        garment("4", "Old coat", missing: true, photos: [], review: true),
        garment("5", "Sold scarf", lifecycle: "sold"),
    ], zoneName: { $0 == "darks" ? "Darks" : "Reds" }, personName: { $0 == "person.alex" ? "Alex" : "Sam" })

    @Test func searchMatchesTaxonomyAndSleevePhrase() {
        var f = ClosetFilters()
        f.query = "navy long sleeve"
        #expect(query.filtered(f).map(\.name) == ["Navy cardigan"])
        f.query = "alex"
        #expect(query.filtered(f).map(\.name) == ["Navy cardigan", "Red tee"])
        f.query = "darks in wash"
        #expect(query.filtered(f).map(\.name) == ["Dark jeans"])
    }

    @Test func archivedHiddenUnlessAsked() {
        var f = ClosetFilters()
        #expect(!query.filtered(f).contains { $0.name == "Sold scarf" })
        f.archived = true
        #expect(query.filtered(f).contains { $0.name == "Sold scarf" })
    }

    @Test func locationAndMissing() {
        #expect(query.filtered(.location(.missing)).map(\.name) == ["Old coat"])
        #expect(query.filtered(.location(.inWash)).map(\.name) == ["Dark jeans"])
        #expect(query.filtered(.bin("darks")).map(\.name) == ["Dark jeans"])
    }

    @Test func facetsAndCountsIgnoreTheirOwnField() {
        var f = ClosetFilters()
        f.toggle("colors", "navy")
        #expect(query.filtered(f).map(\.name) == ["Dark jeans", "Navy cardigan"])
        // Counts for colours skip the colour filter itself (closet.js countFor).
        #expect(query.count("colors", "red", f) == 1)
        f.toggle("type", "top")
        #expect(query.filtered(f).map(\.name) == ["Navy cardigan"])
        f.toggle("type", "top")
        #expect(f.tax["subtype"] == nil)
    }

    @Test func scaleRange() {
        var f = ClosetFilters()
        f.setRange("formality", 2...5)
        #expect(query.filtered(f).map(\.name) == ["Navy cardigan"])
        f.setRange("formality", 1...5)
        #expect(f.tax["formality"] == nil)
    }

    @Test func flags() {
        var f = ClosetFilters()
        f.needsPhoto = true
        #expect(query.filtered(f).map(\.name) == ["Old coat"])
        f = ClosetFilters()
        f.needsReview = true
        #expect(query.filtered(f).map(\.name) == ["Old coat"])
    }

    @Test func facetOptionsHideZeroCounts() {
        let options = query.facetOptions("colors", taxonomy: .standard, ClosetFilters())
        #expect(options.map(\.value) == ["navy", "blue", "red"])
        #expect(options.first?.count == 2)
    }
}
