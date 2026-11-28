import Foundation
import Testing
@testable import LaundryAPI

@Suite("Compatibility rules")
struct CompatibilityRuleTests {
    func info(api: Int = 1, version: String = "0.2.5", capabilities: [String] = ["changes", "if_rev", "phone_tap"],
              minClient: Int? = nil, supported: [Int]? = nil) -> APIInfo {
        APIInfo(apiVersion: api, integrationVersion: version, wardrobeEnabled: true, capabilities: capabilities,
                role: .admin, owner: nil, minClient: minClient, apiVersionsSupported: supported)
    }

    @Test func v025WithoutHelloIsCompatible() {
        #expect(Compatibility.evaluate(info(), clientBuild: 1) == .compatible)
    }

    @Test func newerAPIVersionNeedsAnAppUpdate() {
        let verdict = Compatibility.evaluate(info(api: 2, version: "0.4.0"), clientBuild: 1)
        #expect(verdict == .appTooOld(serverAPIVersion: 2, serverVersion: "0.4.0", minClient: nil))
    }

    @Test func buildBelowMinClientNeedsAnAppUpdate() {
        let verdict = Compatibility.evaluate(info(minClient: 202_612_010_000, supported: [1]), clientBuild: 202_611_290_000)
        if case .appTooOld = verdict {} else { Issue.record("expected appTooOld, got \(verdict)") }
        #expect(Compatibility.evaluate(info(minClient: 202_612_010_000, supported: [1]), clientBuild: 202_612_020_000) == .compatible)
    }

    @Test func serverSupportingOnlyOlderVersionsIsTooOld() {
        let verdict = Compatibility.evaluate(info(supported: [0]), clientBuild: 1)
        if case .serverTooOld = verdict {} else { Issue.record("expected serverTooOld, got \(verdict)") }
    }

    @Test func serverSpeakingSeveralVersionsIncludingOursIsFine() {
        #expect(Compatibility.evaluate(info(api: 2, supported: [1, 2]), clientBuild: 1) == .compatible)
    }

    @Test func helloReasonsWin() {
        let tooOld = HelloResult(compatible: false, reason: "client_too_old", minClient: 5)
        if case .appTooOld = Compatibility.evaluate(info(), hello: tooOld, clientBuild: 1) {} else { Issue.record("client_too_old") }
        let serverOld = HelloResult(compatible: false, reason: "server_too_old", minServer: "0.2.6")
        #expect(Compatibility.evaluate(info(), hello: serverOld, clientBuild: 1) == .serverTooOld(serverVersion: "0.2.5", needs: "0.2.6"))
        #expect(Compatibility.evaluate(info(), hello: HelloResult(compatible: true), clientBuild: 1) == .compatible)
    }

    @Test func missingRequiredCapabilityMeansServerTooOld() {
        let verdict = Compatibility.evaluate(info(capabilities: ["phone_tap"]), clientBuild: 1)
        #expect(verdict == .serverTooOld(serverVersion: "0.2.5", needs: "0.2.3"))
    }

    @Test func missingOptionalCapabilityNeverBlocks() {
        let base = info(capabilities: ["changes", "if_rev"])
        #expect(Compatibility.evaluate(base, clientBuild: 1) == .compatible)
        let permissions = Permissions(base)
        #expect(!permissions.hasPurchaseGroups && !permissions.hasPurchaseAssign)
        #expect(Compatibility.versionAdding(Capability.purchaseGroups) == "0.2.6")
        #expect(Compatibility.versionAdding(Capability.outState) == "0.3")
    }

    @Test func knownErrorCodes() {
        for code in ["conflict", "unauthorized", "tag_not_yours", "invalid_uid", "unknown_garment", "photo_too_large"] {
            #expect(Compatibility.isKnownErrorCode(code), "\(code)")
        }
        #expect(!Compatibility.isKnownErrorCode("quantum_entangled"))
    }

    @Test func apiInfoDecodesV026Fields() throws {
        let json = #"{"api_version":1,"integration_version":"0.2.6","capabilities":["hello"],"min_client":202611290000,"api_versions_supported":[1,2]}"#
        let decoded = try JSONDecoder.laundry.decode(APIInfo.self, from: Data(json.utf8))
        #expect(decoded.minClient == 202_611_290_000)
        #expect(decoded.apiVersionsSupported == [1, 2])
    }

    /// One malformed record no longer empties the whole list.
    @Test func oneBadGarmentDoesNotEmptyTheSnapshot() throws {
        let json = #"{"rev":5,"garments":[{"id":"g1","name":"Shirt","uids":[],"wash_bin":"darks","dry_type":"hang"},{"name":"no id"}]}"#
        _ = DecodeIssues.drain()
        let snapshot = try JSONDecoder.laundry.decode(Snapshot.self, from: Data(json.utf8))
        #expect(snapshot.garments.map(\.id) == ["g1"])
        #expect(DecodeIssues.drain().0 == 1)
    }

    @Test func purchaseCardDecodesV025AndV026Fields() throws {
        let json = #"{"id":"c1","name":"Oxford shirt","cut":"slim","owner":"person.jenna","suggested_owner":"person.jenna","quantity":3,"quantity_locked":true,"garment_ids":["g1"],"history":[{"date":"2026-11-01","store":"Uniqlo","price":29.9,"quantity":1}]}"#
        let card = try JSONDecoder.laundry.decode(PurchaseCard.self, from: Data(json.utf8))
        #expect(card.cut == "slim")
        #expect(card.owner == "person.jenna")
        #expect(card.units == 3 && card.unmatchedUnits == 2)
        #expect(card.quantityLocked)
        #expect(card.history.first?.store == "Uniqlo")
        // v0.2.5 single match still reads as one unit matched.
        let old = try JSONDecoder.laundry.decode(PurchaseCard.self, from: Data(#"{"id":"c2","name":"x","garment_id":"g9"}"#.utf8))
        #expect(old.garmentIDs == ["g9"])
    }
}
