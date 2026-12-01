import Foundation
import Testing
@testable import LaundryAPI

/// Laundry Hub v0.3.16 (app 1.7): the per-card purchase review (capability `purchase_prefill`).
@Suite("Server 0.3.16: purchase review")
struct PurchaseReviewTests {
    static func card() throws -> PurchaseCard { try fixture("purchase_card_review").decode(PurchaseCard.self) }

    // MARK: Decoding

    @Test func reviewFieldsDecodeWithTheirSources() throws {
        let (card, tally) = try DecodeIssues.collect { try Self.card() }
        #expect(card.orderKey == "amazon:112-5550199-0042")
        let fields = try #require(card.reviewFields)
        #expect(fields["name"] == ReviewField(value: "RUMIA Dress", source: "email"))
        #expect(fields["material"]?.value == "95% cotton, 5% spandex")
        let size = try #require(fields["size"])
        #expect(size.value == "L Tall" && size.label == "L" && size.system == "letter" && size.cut == "tall")
        #expect(size.raw == "L Tall" && size.note == nil && size.source == "email")
        #expect(fields["quantity"]?.value == "2", "a number comes through as text")
        #expect(fields["wash_bin"] == ReviewField(value: "bin_darks", source: "suggested", basis: "care"))
        #expect(fields["dry_type"]?.basis == "care")
        #expect(fields["fit_note"] == nil, "a malformed entry is skipped")
        #expect(tally.count == 1 && tally.lastKind == "ReviewField")
    }

    @Test func olderCardsHaveNoReviewFields() throws {
        let json = #"{"id":"c1","name":"Tee","status":"new"}"#
        let card = try JSONValue.parse(Data(json.utf8)).decode(PurchaseCard.self)
        #expect(card.reviewFields == nil && card.orderKey == nil)
        // A broken `review_fields` (not an object) is ignored, not fatal.
        let odd = try JSONValue.parse(Data(#"{"id":"c1","name":"Tee","review_fields":[1,2]}"#.utf8)).decode(PurchaseCard.self)
        #expect(odd.reviewFields == nil && odd.name == "Tee")
    }

    @Test func newFieldsSurviveAnEncodeRoundTrip() throws {
        let card = try Self.card()
        let again = try JSONValue.from(card).decode(PurchaseCard.self)
        #expect(again == card)
        #expect(again.reviewFields?["size"]?.cut == "tall" && again.orderKey == card.orderKey)
    }

    @Test func reviewValuesDecode() throws {
        let values = try fixture("review_values").decode(ReviewValues.self)
        #expect(values.cardID == "01JD2RUMIA0000000000000001" && values.owner == "person.sam")
        #expect(values.fields["wash_bin"] == ReviewField(value: "bin_colors", source: "suggested", basis: "history"))
        let none = try JSONValue.parse(Data(#"{"card_id":"x","owner":null,"fields":{}}"#.utf8)).decode(ReviewValues.self)
        #expect(none.owner == nil && none.fields.isEmpty)
    }

    @Test func tagsSayExactlyWhatTheSourceSays() {
        #expect(ReviewField.tag(for: "email") == "from email")
        #expect(ReviewField.tag(for: "suggested") == "suggested")
        #expect(ReviewField.tag(for: nil) == nil && ReviewField.tag(for: "") == nil)
        #expect(ReviewField.tag(for: "by_user") == "by user", "a newer source is shown as sent")
    }

    // MARK: Gating

    @Test func gatedOnPurchasePrefill() throws {
        #expect(Capability.minimumVersion(Capability.purchasePrefill) == "0.3.16")
        #expect(Compatibility.versionAdding(Capability.purchasePrefill) == "0.3.16")
        let card = try Self.card()
        let base = [Capability.purchases, Capability.purchaseAssign, Capability.careSuggest]
        let old = Permissions(role: .admin, owner: "person.heather", capabilities: base, wardrobeEnabled: true)
        let new = Permissions(role: .admin, owner: "person.heather", capabilities: base + [Capability.purchasePrefill],
                              wardrobeEnabled: true)
        #expect(!old.hasPurchasePrefill && !old.canReviewCard(card), "0.3.15: no per-card review")
        #expect(new.hasPurchasePrefill && new.canReviewCard(card))
        // Members: only cards assigned to them.
        let member = Permissions(role: .member, owner: "person.sam", capabilities: base + [Capability.purchasePrefill],
                                 wardrobeEnabled: true)
        var mine = card
        mine.owner = "person.sam"
        #expect(member.canReviewCard(mine) && !member.canReviewCard(card))
        #expect(!member.reviewAsksOwner && new.reviewAsksOwner)
        // review_values is a read with the purchase policy.
        #expect(!LaundryCommand.reviewValues("x").isMutating)
        #expect(Policy.of("purchases/review_values") == .assigned)
        #expect(member.allows(.reviewValues(mine.id), card: mine) && !member.allows(.reviewValues(card.id), card: card))
    }

    // MARK: The review state

    @Test func prefillsFromTheCardAndStartsAtTheRightStep() throws {
        let card = try Self.card()
        let admin = PurchaseReviewState(card: card, isMember: false, me: "person.heather")
        #expect(admin.step == .owner && admin.steps == [.owner, .details, .care, .finish])
        #expect(admin.owner == "person.heather", "preselected to the signed-in person")
        #expect(admin.value("size") == "L Tall" && admin.tag("size") == "from email")
        #expect(admin.value("wash_bin") == "bin_darks" && admin.tag("wash_bin") == "suggested")
        #expect(admin.seen == [card.id])
        let member = PurchaseReviewState(card: card, isMember: true, me: "person.sam", carryOwner: .some(nil))
        #expect(member.step == .details && member.steps == [.details, .care, .finish] && member.owner == "person.sam")
        // Nothing from the email: blank, untagged.
        let bare = PurchaseReviewState(card: PurchaseCard(id: "b", name: "Tee"), isMember: false, me: nil)
        #expect(bare.value("brand") == "" && bare.tag("brand") == nil && bare.owner == nil)
    }

    @Test func editingDropsTheTag() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        state.set("size", "L Tall")
        #expect(state.tag("size") == "from email", "the same value keeps its tag")
        state.set("size", "XL Tall")
        #expect(state.tag("size") == nil && state.value("size") == "XL Tall")
        state.set("wash_bin", "bin_colors")
        #expect(state.tag("wash_bin") == nil && state.touched.contains("wash_bin"))
    }

    @Test func reviewValuesFillOnlyWhatWasntPicked() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        state.set("dry_type", "dry_flat")
        let values = try fixture("review_values").decode(ReviewValues.self)
        state.apply(values)
        #expect(state.value("wash_bin") == "bin_colors" && state.tag("wash_bin") == "suggested")
        #expect(state.value("dry_type") == "dry_flat" && state.tag("dry_type") == nil, "the user's pick stays")
        #expect(state.value("size") == "L Tall", "text fields come from the card")
        // Nothing to go on for this owner: back to "Suggest for me".
        var other = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        other.apply(ReviewValues(cardID: "x", owner: nil, fields: ReviewFields()))
        #expect(other.value("wash_bin") == "" && other.tag("wash_bin") == nil)
    }

    @Test func theNewGarmentCall() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: "person.heather")
        state.owner = nil  // "No owner"
        state.set("brand", "")
        var command = state.command
        #expect(command.name == "purchases/new_garment" && command.isMutating)
        #expect(command.params["card_id"]?.stringValue == "01JD2RUMIA0000000000000001")
        #expect(command.params["owner"] == .null, "admins send null for No owner")
        #expect(command.params["size"]?.stringValue == "L Tall")
        #expect(command.params["care"] == .object(["wash_bin": "bin_darks", "dry_type": "dry_hang"]))
        let fields = try #require(command.params["fields"]?.objectValue)
        #expect(fields["name"]?.stringValue == "RUMIA Dress" && fields["brand"] == .null)
        #expect(fields["material"]?.stringValue == "95% cotton, 5% spandex" && fields["care"]?.stringValue != nil)
        // Decide care later wins over the picks; nothing picked = accept the suggestion.
        state.decideCareLater = true
        #expect(state.command.params["care"]?.stringValue == "later")
        var blank = PurchaseReviewState(card: PurchaseCard(id: "b", name: "Tee"), isMember: true, me: "person.sam")
        command = blank.command
        #expect(command.params["care"]?.stringValue == "accept")
        #expect(command.params["owner"] == nil, "members leave owner out")
        #expect(command.params["size"] == .null)
        blank.set("name", "  ")
        #expect(blank.command.params["fields"]?.objectValue?["name"] == nil, "an empty name isn't sent")
    }

    // MARK: Next item in this order

    @Test func nextInOrderStaysOnTheCardThenTheOrder() {
        func card(_ id: String, order: String?, remaining: Int, status: String = "new") -> PurchaseCard {
            PurchaseCard(id: id, status: status, name: id, quantity: max(1, remaining), remaining: remaining, orderKey: order)
        }
        let cards = [card("a", order: "o1", remaining: 1), card("b", order: "o1", remaining: 2),
                     card("c", order: "o2", remaining: 1), card("d", order: "o1", remaining: 0, status: "matched"),
                     card("e", order: "o1", remaining: 1, status: "dismissed"), card("f", order: nil, remaining: 1)]
        // The same card while units remain.
        #expect(PurchaseReviewState.nextInOrder(cardID: "b", orderKey: "o1", seen: ["b"], in: cards)?.id == "b")
        // Then another waiting card from the same order, not yet opened.
        var done = cards
        done[1].remaining = 0
        done[1].status = "matched"
        #expect(PurchaseReviewState.nextInOrder(cardID: "b", orderKey: "o1", seen: ["b"], in: done)?.id == "a")
        #expect(PurchaseReviewState.nextInOrder(cardID: "b", orderKey: "o1", seen: ["b", "a"], in: done) == nil,
                "matched, dismissed and seen cards don't come back")
        #expect(PurchaseReviewState.nextInOrder(cardID: "c", orderKey: "o2", seen: ["c"], in: cards)?.id == "c")
        #expect(PurchaseReviewState.nextInOrder(cardID: "f", orderKey: nil, seen: ["f"],
                                                in: cards.filter { $0.id != "f" }) == nil, "no order key: nothing else")
        // An "updated" card is still waiting.
        var updated = done
        updated[0].status = "updated"
        #expect(PurchaseReviewState.nextInOrder(cardID: "b", orderKey: "o1", seen: ["b"], in: updated)?.id == "a")
    }

    @Test func theNextPassKeepsTheOwnerAndCount() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: "person.heather")
        state.owner = "person.sam"
        state.added = 1
        let other = PurchaseCard(id: "other", name: "Belt", orderKey: state.orderKey)
        let next = state.next(other, me: "person.heather")
        #expect(next.owner == "person.sam", "the owner chosen last stays for this review")
        #expect(next.added == 1 && next.seen == [state.cardID, "other"] && next.step == .owner)
        state.owner = nil
        #expect(state.next(other, me: "person.heather").owner == nil, "No owner carries over too")
    }
}
