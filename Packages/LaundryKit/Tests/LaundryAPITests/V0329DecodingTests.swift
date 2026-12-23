import Foundation
@testable import LaundryAPI
import Testing

/// Laundry Hub v0.3.29: a garment carries `structured` and `details.care_symbols`; sizes keep their extras.
@Suite struct V0329DecodingTests {
    @Test func garmentCarriesPickerValues() throws {
        let json = #"""
        {"id":"v","uids":[],"name":"Vest","owner":null,"wash_bin":null,"dry_type":null,"state":"put_away","location":null,
         "details":{"v":1,"care_symbols":["w30","gentle","nonchlor"],"colors":[{"family":"green","shade":null,"name":"Estate Green"}]},
         "structured":{"kind":"outerwear","size":{"system":"letter","label":"XL","length":"tall"},
                       "colors":[{"family":"green","shade":null,"name":"Estate Green"}],"materials":[],"shape":{"hood":"none"},
                       "care_symbols":["w30","gentle","nonchlor"],"pattern":null}}
        """#
        let g = try JSONDecoder().decode(Garment.self, from: Data(json.utf8))
        #expect(g.v3.structured?.kind == "outerwear")
        #expect(g.v3.structured?.size == ReviewSize(system: "letter", label: "XL", length: "tall"))
        #expect(g.v3.structured?.colors.first?.name == "Estate Green")
        #expect(g.v3.structured?.shape == ["hood": "none"])
        #expect(g.v3.labelDetails?.careSymbols == ["w30", "gentle", "nonchlor"])
    }

    @Test func badValuesDontBreakTheGarment() throws {
        let json = #"{"id":"v","uids":[],"name":"Vest","state":"put_away","details":{"care_symbols":5},"structured":"nope"}"#
        let g = try JSONDecoder().decode(Garment.self, from: Data(json.utf8))
        #expect(g.v3.structured == nil)
        #expect(g.v3.labelDetails?.careSymbols ?? [] == [])
    }

    @Test func sizeKeepsItsExtras() throws {
        let json = #"{"label":"XL","system":"letter","cut":"tall","kind":"outerwear","length":"tall","region":"US","waist":null}"#
        let size = try JSONDecoder().decode(GarmentSize.self, from: Data(json.utf8))
        #expect(size.kind == "outerwear")
        #expect(size.length == "tall")
        let back = try JSONSerialization.jsonObject(with: JSONEncoder().encode(size)) as? [String: Any]
        #expect(back?["kind"] as? String == "outerwear")
        #expect(back?["length"] as? String == "tall")
        #expect(back?["region"] as? String == "US")
    }

    @Test func onlyAdminsGetTheBigEditor() throws {
        var g = try JSONDecoder().decode(Garment.self, from: Data(#"{"id":"v","uids":[],"name":"Vest","state":"put_away"}"#.utf8))
        g.v3.structured = StructuredValues(kind: "top")
        let caps = [Capability.garmentStructured]
        #expect(Permissions(role: .admin, owner: nil, capabilities: caps, wardrobeEnabled: true).canEditStructured(g))
        #expect(!Permissions(role: .member, owner: "person.alex", capabilities: caps, wardrobeEnabled: true).canEditStructured(g))
        #expect(!Permissions(role: .admin, owner: nil, capabilities: [], wardrobeEnabled: true).canEditStructured(g))
        g.owner = "person.alex"
        #expect(Permissions(role: .member, owner: "person.alex", capabilities: caps, wardrobeEnabled: true)
            .allows(.garmentStructured("v", StructuredValues(), blend: false), garment: g))
    }
}
