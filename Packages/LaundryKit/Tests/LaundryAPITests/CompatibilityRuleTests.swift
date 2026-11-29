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
        let json = #"{"api_version":1,"integration_version":"0.2.6","capabilities":[],"min_client":202611290000,"api_versions_supported":[1,2]}"#
        let decoded = try JSONDecoder.laundry.decode(APIInfo.self, from: Data(json.utf8))
        #expect(decoded.minClient == 202_611_290_000)
        #expect(decoded.apiVersionsSupported == [1, 2])
    }

    /// One malformed record no longer empties the whole list.
    @Test func oneBadGarmentDoesNotEmptyTheSnapshot() throws {
        let json = #"{"rev":5,"garments":[{"id":"g1","name":"Shirt","uids":[],"wash_bin":"darks","dry_type":"hang"},{"name":"no id"}]}"#
        // Its own tally: other suites decoding in parallel can't change the count.
        let (snapshot, tally) = try DecodeIssues.collect { try JSONDecoder.laundry.decode(Snapshot.self, from: Data(json.utf8)) }
        #expect(snapshot.garments.map(\.id) == ["g1"])
        #expect(tally.count == 1)
    }

    /// The v0.2.6 card view (purchases.py `view`).
    @Test func purchaseCardDecodesV026View() throws {
        let json = #"{"id":"c1","status":"new","name":"Oxford shirt","cut":"slim tall","fit":"slim","size_cut":"tall","owner":"person.jenna","suggested_owner":null,"quantity":3,"quantity_locked":true,"matches":[{"garment_id":"g1","units":1}],"remaining":2,"dismissed_units":0,"garment_id":"g1","history":[{"id":"01J","order_ref":"U-1","order_date":"2026-11-01","store":"Uniqlo","unit_price":29.9,"currency":"USD","quantity":3}]}"#
        let card = try JSONDecoder.laundry.decode(PurchaseCard.self, from: Data(json.utf8))
        #expect(card.fit == "slim" && card.sizeCut == "tall")
        #expect(card.owner == "person.jenna")
        #expect(card.units == 3 && card.matchedUnits == 1 && card.unmatchedUnits == 2)
        #expect(card.garmentIDs == ["g1"])
        #expect(card.quantityLocked)
        #expect(card.history.first?.id == "01J")
        #expect(card.history.first?.unitPrice == 29.9)
        // A pre-0.2.6 matched card reads as one match of all its units.
        let old = try JSONDecoder.laundry.decode(PurchaseCard.self, from: Data(#"{"id":"c2","name":"x","status":"matched","garment_id":"g9","quantity":2}"#.utf8))
        #expect(old.garmentIDs == ["g9"] && old.matchedUnits == 2 && old.unmatchedUnits == 0)
    }

    @Test func v026ApiInfoTriggersHello() throws {
        let json = #"{"api_version":1,"api_versions_supported":[1],"min_client":1,"integration_version":"0.2.6","capabilities":["changes","if_rev","purchase_groups","purchase_assign"]}"#
        let decoded = try JSONDecoder.laundry.decode(APIInfo.self, from: Data(json.utf8))
        #expect(decoded.hasHello)
        #expect(Compatibility.evaluate(decoded, clientBuild: 202_611_281_200) == .compatible)
        #expect(!info().hasHello, "v0.2.5 has no hello")
    }

    @Test func memberPurchasePolicy() {
        let member = Permissions(role: .member, owner: "person.riley", capabilities: ["purchase_assign", "purchases"], wardrobeEnabled: true)
        let mine = PurchaseCard(id: "c1", name: "x", owner: "person.riley")
        let theirs = PurchaseCard(id: "c2", name: "y", owner: "person.alex")
        #expect(member.allows(.matchPurchase(card: "c1", garment: "g"), card: mine))
        #expect(member.allows(.dismissPurchase("c1", notClothing: true), card: mine))
        #expect(!member.allows(.dismissPurchase("c2"), card: theirs))
        #expect(!member.allows(.assignPurchases(["c1"], owner: nil), card: mine), "assigning is admin-only")
        #expect(!member.allows(.setPurchaseQuantity("c1", 2), card: mine))
    }
}
