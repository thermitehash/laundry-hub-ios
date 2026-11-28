import Testing
@testable import LaundryAPI

/// Mirrors the server's permission matrix (tests/test_app_api.py in v0.2.3).
@Suite("Permissions")
struct PermissionTests {
    let mine = Garment(id: "g1", uids: ["04A1B2C3"], name: "Mine", owner: "person.alex", washBin: "b", dryType: "d")
    let theirs = Garment(id: "g2", uids: ["04A1B2C4"], name: "Theirs", owner: "person.sam", washBin: "b", dryType: "d")
    let member = Permissions(role: .member, owner: "person.alex", capabilities: ["phone_tap", "url_import", "ai_describe"], wardrobeEnabled: true)
    let admin = Permissions.admin

    static let adminOnly: [LaundryCommand] = [
        .createGarment(uid: "04A1B2C5", name: "x", washBin: "b", dryType: "d", owner: nil, notes: nil, location: nil),
        .deleteGarment("g1"), .setLocation("g1", .closet1), .describe("g1"), .setField(["g1"], field: "type", value: "top"),
        .reassign(field: "wash_bin", to: "b", garmentIDs: ["g1"]), .flashZone("b"), .dismissUnknown("04A1B2C5"),
        .importURL("https://example.com"), .applyImport("g1", token: "t", fields: [], images: []),
        .updateOwner("person.alex", workLabel: "School"), .matchPurchase(card: "c", garment: "g1"),
        .dismissPurchase("c"), .restorePurchase("c"), .uniformOffer(storeKey: "s", accept: true), .checkPurchases,
        .suggestPurchases(owner: nil, washBin: nil),
    ]

    @Test(arguments: adminOnly)
    func adminOnlyCommands(command: LaundryCommand) {
        #expect(admin.allows(command, garment: mine))
        #expect(!member.allows(command, garment: mine))
    }

    @Test(arguments: [LaundryCommand.apiInfo, .data, .changes(since: 1), .subscribe,
                      .photoURL(garmentID: "g1", filename: "a.jpg", size: .thumb)])
    func readCommands(command: LaundryCommand) {
        #expect(member.allows(command))
        #expect(Policy.of(command.name) == .read)
    }

    @Test func ownCommandsOnOwnGarmentOnly() {
        let commands: [LaundryCommand] = [
            .updateGarment("g", ["name": "New"]), .updateGarment("g", ["notes": "x"]),
            .wardrobe("g", ["size": ["label": "M"]]), .wardrobe("g", ["wear_for": "work"]),
            .removePhoto("g", "a.jpg"), .reorderPhotos("g", ["a.jpg"]),
        ]
        for command in commands {
            #expect(member.allows(command, garment: mine), "\(command.name)")
            #expect(!member.allows(command, garment: theirs), "\(command.name)")
        }
    }

    @Test func memberFieldLimits() {
        #expect(!member.allows(.updateGarment("g1", ["owner": "person.sam"]), garment: mine))
        #expect(!member.allows(.updateGarment("g1", ["wash_bin": "b2"]), garment: mine))
        #expect(!member.allows(.wardrobe("g1", ["uniform": true]), garment: mine))
        #expect(!member.allows(.wardrobe("g1", ["purchase": .null]), garment: mine))
        #expect(member.allows(.updateGarment("g1", ["name": "x"]).withIfRev(3), garment: mine))
    }

    @Test func taps() {
        #expect(member.allows(.tap(uid: "04A1B2C4", deviceName: "p")))
        #expect(member.allows(.tap(uid: "04A1B2C3", deviceName: "p", action: "put_away:closet_1"), garment: mine))
        #expect(!member.allows(.tap(uid: "04A1B2C4", deviceName: "p", action: "put_away:closet_1"), garment: theirs))
    }

    @Test func uiHiding() {
        #expect(!member.canDelete && admin.canDelete)
        #expect(!member.canBulkEdit && admin.canBulkEdit)
        #expect(!member.canCreateGarments)
        #expect(!member.canUsePurchases)
        #expect(!member.canDescribe, "AI describe is admin-only even with the capability")
        #expect(!member.canImportURL)
        #expect(member.canSee(mine) && !member.canSee(theirs))
        #expect(member.canEditField("name", of: mine))
        #expect(member.canEditField("size", of: mine))
        #expect(!member.canEditField("description", of: mine), "describe_fields is admin-only since v0.2.4")
        #expect(!member.allows(.describeFields("g", ["type": "top"]), garment: mine))
        #expect(!member.allows(.resetField("g", "type"), garment: mine))
        #expect(member.canEditField("photos", of: mine))
        #expect(!member.canEditField("owner", of: mine))
        #expect(!member.canEditField("uniform", of: mine))
        #expect(!member.canEditField("name", of: theirs))
        #expect(member.canMove(mine) && !member.canMove(theirs))
        #expect(!member.canSetLocation(mine))
        #expect(!member.showsOutPile)
        let v03 = Permissions(role: .admin, owner: nil, capabilities: ["out_state"], wardrobeEnabled: true)
        #expect(v03.showsOutPile)
    }

    @Test func memberWithoutOwnerSeesNothing() {
        let orphan = Permissions(role: .member, owner: nil, capabilities: ["phone_tap"], wardrobeEnabled: true)
        #expect(!orphan.canSee(mine))
        #expect(!orphan.canEdit(mine))
    }
}
