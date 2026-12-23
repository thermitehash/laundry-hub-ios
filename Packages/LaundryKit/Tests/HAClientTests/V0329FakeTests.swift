@testable import FakeHA
import Foundation
@testable import LaundryAPI
import Testing

/// Laundry Hub v0.3.29 (app 1.18): the garment page opens the review's pickers (`garment_structured`).
@Suite("Server 0.3.29: garment pickers")
struct V0329FakeTests {
    static let admin = FakeHAServer.User(token: "demo", role: .admin, owner: "person.alex", name: "Alex")
    static let member = FakeHAServer.User(token: "m", role: .member, owner: "person.alex", name: "Alex")

    static func garment(_ server: FakeHAServer, _ name: String) async throws -> Garment {
        let data = try await server.handle(LaundryCommand("data"), user: admin)
        let garments = try (data["garments"] ?? .array([])).decode([Garment].self)
        return try #require(garments.first { $0.name == name })
    }

    @Test func capabilityNamesItsRelease() {
        #expect(Capability.minimumVersion(Capability.garmentStructured) == "0.3.29")
        #expect(DemoData.capabilities.contains(Capability.garmentStructured))
        #expect(!DemoData.capabilities0328.contains(Capability.garmentStructured))
    }

    @Test func pickersOpenWithWhatWasChosen() async throws {
        let server = await DemoData.server()
        let cardigan = try await Self.garment(server, "Navy cardigan")
        let values = try #require(cardigan.v3.structured)
        #expect(values.kind == "top")
        #expect(values.colors == [ReviewColor(family: "blue", shade: "navy")])
        #expect(values.materials.map(\.name) == ["wool"])
        #expect(values.shape["sleeve_length"] == "long")
        #expect(values.careSymbols == ["hand", "nobleach", "notumble", "flat", "ilow"])
        let jeans = try await Self.garment(server, "Dark wash jeans")
        #expect(jeans.v3.structured?.size == ReviewSize(system: "waist-inseam", waist: 32, inseam: 30))
    }

    @Test func savingChangesOnlyWhatChanged() async throws {
        let server = await DemoData.server()
        let cardigan = try await Self.garment(server, "Navy cardigan")
        var values = try #require(cardigan.v3.structured)
        values.colors = [ReviewColor(family: "green", shade: "forest")]
        values.careSymbols = ["w30", "gentle"]
        let reply = try await server.handle(.garmentStructured(cardigan.id, values, blend: false), user: Self.admin)
        let saved = try #require(try reply["garment"]?.decode(Garment.self))
        #expect(saved.description?.colors?.map(\.name) == ["forest"])
        #expect(saved.description?.material == ["wool"], "untouched sections stay")
        #expect(saved.v3.labelDetails?.careSymbols == ["w30", "gentle"])
        #expect(saved.v3.structured?.colors == values.colors)
    }

    @Test func membersChangeOnlyTheirSize() async throws {
        let server = await DemoData.server()
        let cardigan = try await Self.garment(server, "Navy cardigan")
        var values = try #require(cardigan.v3.structured)
        values.size = ReviewSize(system: "letter", label: "L")
        let reply = try await server.handle(.garmentStructured(cardigan.id, values, blend: false), user: Self.member)
        #expect(try reply["garment"]?.decode(Garment.self).size?.label == "L")
        values.pattern = "striped"
        await #expect(throws: (any Error).self) {
            _ = try await server.handle(.garmentStructured(cardigan.id, values, blend: false), user: Self.member)
        }
    }

    @Test func olderServersDontOfferIt() async throws {
        let server = await DemoData.server()
        await server.setCapabilities(DemoData.capabilities0328)
        let cardigan = try await Self.garment(server, "Navy cardigan")
        #expect(cardigan.v3.structured == nil)
    }
}
