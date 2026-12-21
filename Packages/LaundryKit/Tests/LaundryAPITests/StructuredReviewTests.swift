import Foundation
import Testing
@testable import LaundryAPI

/// Laundry Hub v0.3.18 (app 1.11): the purchase review's pickers (capabilities
/// `structured_review`, `review_suggestions`, `care_symbols`, `purchase_reread`).
@Suite("Server 0.3.18: structured review and care symbols")
struct StructuredReviewTests {
    static func vocabulary() throws -> ReviewVocabulary { try fixture("review_vocabulary").decode(ReviewVocabulary.self) }
    static func card() throws -> PurchaseCard { try fixture("purchase_card_structured").decode(PurchaseCard.self) }

    // MARK: Decoding

    @Test func vocabularyDecodesEveryPicker() throws {
        let v = try Self.vocabulary()
        #expect(v.version == 1)
        #expect(v.kinds.map(\.key).prefix(5) == ["top", "bottom", "dress", "outerwear", "shoes"])
        #expect(v.kind("bottom")?.sizeSystems.first == "waist-inseam")
        #expect(v.kind("bottom")?.shape.contains { $0.key == "rise" } == true, "pants offer how high they ride")
        #expect(v.kind("top")?.shape.contains { $0.key == "sleeve_length" } == true, "shirts offer sleeve length")
        #expect(v.size.shoeSizes["womens"]?.last == "15", "women's shoes go to 15")
        #expect(v.size.lengths.map(\.value) == ["petite", "regular", "tall"])
        #expect(v.colors.max == 3 && v.materials.max == 4)
        #expect(v.family("grey")?.label == "Gray", "labels are US English, keys unchanged")
        #expect(v.family("green")?.shades.contains { $0.key == "forest" } == true)
        #expect(v.care.groups.map(\.key) == ["wash", "bleach", "dry", "iron", "professional"])
        #expect(v.symbol("w30")?.word == "Cold", "wash temperatures carry the word tags print")
        #expect(v.symbol("gentle")?.word == "Gentle / Delicate", "tags print either word for the same cycle")
        #expect(v.symbol("gentle")?.label == "Gentle", "the stored label stays as the server sent it")
        #expect(v.care.turnsOff["hand"] == ["normal", "perm", "gentle"])
    }

    @Test func snapshotCarriesTheVocabulary() throws {
        let vocab = try fixture("review_vocabulary")
        let meta = try JSONValue.object(["review_vocabulary": vocab]).decode(SnapshotMeta.self)
        #expect(meta.reviewVocabulary?.kinds.count == 14)
        let older = try JSONValue.object([:]).decode(SnapshotMeta.self)
        #expect(older.reviewVocabulary == nil)
        let broken = try JSONValue.object(["review_vocabulary": .string("x")]).decode(SnapshotMeta.self)
        #expect(broken.reviewVocabulary == nil, "a broken vocabulary is dropped, not fatal")
        // The app caches the snapshot's meta: the vocabulary must survive the round trip.
        let again = try JSONValue.from(meta).decode(SnapshotMeta.self)
        #expect(again.reviewVocabulary == meta.reviewVocabulary)
        let card = try Self.card()
        #expect(try JSONValue.from(card).decode(PurchaseCard.self).reviewStructured == card.reviewStructured)
    }

    @Test func landsEndVestPrefillsEveryPicker() throws {
        let card = try Self.card()
        #expect(card.reviewFields?["brand"] == ReviewField(value: "Lands' End", source: "store"))
        let structured = try #require(card.reviewStructured)
        let (values, sources) = structured.values.start
        #expect(values.kind == "outerwear" && sources["kind"] == "name")
        #expect(values.size == ReviewSize(system: "letter", label: "XL", length: "tall"))
        #expect(values.colors.first?.family == "green" && values.colors.first?.name == "Estate Green")
        #expect(values.shape["sleeve_length"] == "sleeveless")
        #expect(values.careSymbols == ["w30", "gentle", "tlow"])
        #expect(structured.options.brand.first == "Lands' End")
    }

    @Test func olderCardsHaveNoStructuredReview() throws {
        let card = try JSONValue.parse(Data(#"{"id":"c1","name":"Tee","status":"new"}"#.utf8)).decode(PurchaseCard.self)
        #expect(card.reviewStructured == nil)
        let state = PurchaseReviewState(card: card, isMember: false, me: nil)
        #expect(state.structured == nil, "0.3.17 and older keep the plain text boxes")
    }

    // MARK: Sizes

    @Test func sizeLabelsReadLikeTheTag() throws {
        let v = try Self.vocabulary()
        #expect(v.sizeLabel(ReviewSize(system: "letter", label: "XL", length: "tall")) == "XL Tall")
        #expect(v.sizeLabel(ReviewSize(system: "letter", label: "M", length: "regular")) == "M")
        #expect(v.sizeLabel(ReviewSize(system: "numeric", label: "18", region: "UK")) == "18 UK")
        #expect(v.sizeLabel(ReviewSize(system: "numeric", label: "8", region: "US")) == "8")
        #expect(v.sizeLabel(ReviewSize(system: "waist-inseam", waist: 32, inseam: 30)) == "32 × 30")
        #expect(v.sizeLabel(ReviewSize(system: "shoe", label: "8.5", gender: "womens", width: "wide")) == "Women's 8.5 W")
        #expect(v.sizeLabel(ReviewSize(system: "one-size")) == "One size")
        #expect(v.sizeLabel(ReviewSize(system: "waist-inseam", waist: 32)) == "", "both inches or nothing")
    }

    @Test func sizesConvertByCountry() throws {
        let v = try Self.vocabulary()
        #expect(v.numericSizes(region: "US") == v.size.numericUS)
        #expect(v.numericSizes(region: "UK").contains("12"), "US 8 is UK 12")
        #expect(!v.shoeSizes(gender: "womens", region: "EU").isEmpty)
        #expect(v.shoeSizes(gender: "kids", region: "EU") == v.size.shoeSizes["kids"], "kids' shoes are US only")
        #expect(v.sizeSystems(for: "shoes") == ["shoe", "other"], "as printed is always offered last")
        #expect(v.sizeSystems(for: nil) == ["letter", "numeric", "other"])
    }

    @Test func sizeIsCompleteOnlyWithEnough() {
        #expect(!ReviewSize(system: "letter").isComplete)
        #expect(ReviewSize(system: "letter", label: "S").isComplete)
        #expect(!ReviewSize(system: "waist-inseam", waist: 30).isComplete)
        #expect(ReviewSize(system: "one-size").isComplete)
    }

    // MARK: Care rules

    @Test func careKeepsOnePerRowAndHonorsDoNot() throws {
        let v = try Self.vocabulary()
        var picked = v.toggleCare("w30", in: [])
        picked = v.toggleCare("w40", in: picked)
        #expect(picked == ["w40"], "one temperature")
        picked = v.toggleCare("gentle", in: picked)
        picked = v.toggleCare("hand", in: picked)
        #expect(picked == ["hand"], "hand wash replaces the temperature and turns the machine cycles off")
        #expect(v.turnedOff(picked).isSuperset(of: ["normal", "perm", "gentle"]))
        picked = v.toggleCare("nowash", in: picked)
        #expect(picked == ["nowash"])
        #expect(v.turnedOff(picked).contains("w30"))
        picked = v.toggleCare("nowash", in: picked)
        #expect(picked.isEmpty, "tapping again turns it off")
    }

    @Test func addOnsSitBesideTheirRowsPick() throws {
        let v = try Self.vocabulary()
        var picked = v.toggleCare("line", in: [])
        picked = v.toggleCare("shade", in: picked)
        #expect(picked == ["line", "shade"])
        picked = v.toggleCare("flat", in: picked)
        #expect(picked == ["flat", "shade"], "a new pick replaces the old one, the add-on stays")
        picked = v.toggleCare("ilow", in: picked)
        picked = v.toggleCare("nosteam", in: picked)
        picked = v.toggleCare("noiron", in: picked)
        #expect(!picked.contains("ilow") && !picked.contains("nosteam") && picked.contains("noiron"))
    }

    // MARK: Color from a picture

    @Test func nearestColorFindsFamilyAndShade() throws {
        let v = try Self.vocabulary()
        let navy = try #require(v.nearestColor(red: 0x1F, green: 0x2A, blue: 0x44))
        #expect(navy.family == "blue")
        let white = try #require(v.nearestColor(red: 250, green: 250, blue: 250))
        #expect(white.family == "white")
        let red = try #require(v.nearestColor(red: 200, green: 30, blue: 40))
        #expect(red.family == "red")
        #expect(!red.label.isEmpty)
    }

    // MARK: The review's state and command

    @Test func pickersStartFromThePrefillAndSendReview() throws {
        let v = try Self.vocabulary()
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: "person.heather")
        #expect(state.structuredTag("kind") == "from name" && state.structuredTag("size") == "from email")
        #expect(state.colorFocus == 0)
        state.tapShade("forest")
        #expect(state.structured?.colors.first?.shade == "forest" && state.structuredTag("colors") == nil)
        let added = state.tapMaterial("polyester", max: v.materials.max)
        #expect(added)
        state.tapCare("nobleach", vocabulary: v)
        let command = state.command
        #expect(command.name == "purchases/new_garment")
        #expect(command.params["size"] == nil || command.params["size"] == .null, "with review.size the plain size is left out")
        let review = try #require(command.params["review"])
        #expect(review["kind"]?.stringValue == "outerwear")
        #expect(review["size"]?["length"]?.stringValue == "tall")
        #expect(review["colors"]?.arrayValue?.first?["name"]?.stringValue == "Estate Green")
        #expect(review["materials"]?.arrayValue?.first?["name"]?.stringValue == "polyester")
        #expect(review["care_symbols"]?.arrayValue?.compactMap(\.stringValue) == ["w30", "gentle", "nobleach", "tlow"])
        let fields = try #require(command.params["fields"])
        #expect(fields["brand"]?.stringValue == "Lands' End")
        #expect(fields["color"] == nil && fields["material"] == nil && fields["care"] == nil)
    }

    @Test func kindChangeDropsRowsThatNoLongerFit() throws {
        let v = try Self.vocabulary()
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        state.setKind("shoes", vocabulary: v)
        #expect(state.structured?.kind == "shoes")
        #expect(state.structured?.shape.isEmpty == true, "sleeve length isn't a shoe row")
        #expect(state.structured?.size == nil, "a letter size isn't a shoe size")
        state.setKind("shoes", vocabulary: v)
        #expect(state.structured?.kind == nil, "tapping the picked kind clears it")
    }

    @Test func colorsStopAtTheMaximumAndBlendNeedsAHundred() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        let black = state.tapColor("black", max: 3)
        let white = state.tapColor("white", max: 3)
        let red = state.tapColor("red", max: 3)
        #expect(black && white && !red, "three colors at most")
        #expect(state.structured?.colors.map(\.family) == ["green", "black", "white"], "first = main")
        state.tapMaterial("cotton", max: 4)
        state.tapMaterial("nylon", max: 4)
        state.edit("materials") { $0.materials[0].percent = 60; $0.materials[1].percent = 40 }
        #expect(state.structured?.blendTotal == 100)
        let off = state.structured!.json(blend: false)
        #expect(off["materials"]?.arrayValue?.first?["percent"] == .null, "percentages only with Blend on")
        #expect(state.structured!.json(blend: true)["materials"]?.arrayValue?.first?["percent"]?.intValue == 60)
    }

    @Test func sizePickersFollowThePanel() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        state.pickSize("system", "numeric")
        #expect(state.structured?.size == ReviewSize(system: "numeric", region: "US"))
        state.pickSize("label", "18")
        state.pickSize("region", "UK")
        #expect(state.structured?.size?.label == nil, "a new country clears the size")
        state.pickSize("system", "shoe")
        state.pickSize("gender", "womens")
        state.pickSize("width", "wide")
        state.pickSize("label", "15")
        #expect(state.structured?.size == ReviewSize(system: "shoe", label: "15", region: "US", gender: "womens", width: "wide"))
        state.pickSize("gender", "kids")
        #expect(state.structured?.size?.width == "wide" && state.structured?.size?.region == "US")
        state.pickSize("width", "wide")
        #expect(state.structured?.size?.width == nil, "tapping the width again clears it")
        state.setInches("waist", 32)
        state.setInches("inseam", 30)
        #expect(state.structured?.size == ReviewSize(system: "waist-inseam", waist: 32, inseam: 30))
        state.pickSize("system", "one-size")
        #expect(state.structured?.size?.isComplete == true)
        state.setPrintedSize("0/3M and a very long label")
        #expect(state.structured?.size == ReviewSize(system: "other", label: "0/3M and a very long"))
        #expect(state.structuredTag("size") == nil)
    }

    @Test func blendMustAddUpBeforeSending() throws {
        var state = PurchaseReviewState(card: try Self.card(), isMember: false, me: nil)
        #expect(state.blendIsValid)
        state.tapMaterial("cotton", max: 4)
        state.tapMaterial("nylon", max: 4)
        state.blend = true
        #expect(!state.blendIsValid)
        state.edit("materials") { $0.materials[0].percent = 70; $0.materials[1].percent = 30 }
        #expect(state.blendIsValid)
        state.edit("materials") { $0.materials[1].percent = 20 }
        #expect(!state.blendIsValid)
        state.blend = false
        #expect(state.blendIsValid, "without percentages anything goes")
    }

    @Test func rereadIsAnAdminWrite() {
        let command = LaundryCommand.purchaseReread(["a", "b"])
        #expect(command.name == "purchases/reread" && command.isMutating)
        #expect(command.params["card_ids"]?.arrayValue?.count == 2)
    }

    // MARK: 1.11 (15): Cancel keeps the choices so far

    @Test func cancelledReviewComesBackWhereItWasLeft() throws {
        let card = try Self.card()
        var state = PurchaseReviewState(card: card, isMember: false, me: "person.heather")
        state.owner = "person.sam"
        state.set("brand", "Lands' End")
        state.edit("pattern") { $0.pattern = "striped" }
        state.step = .care
        let data = try JSONEncoder().encode(state.draft)
        let draft = try JSONDecoder().decode(ReviewDraft.self, from: data)
        var reopened = PurchaseReviewState(card: card, isMember: false, me: "person.heather")
        reopened.restore(draft)
        #expect(reopened.step == .care)
        #expect(reopened.owner == "person.sam")
        #expect(reopened.value("brand") == "Lands' End")
        #expect(reopened.structured?.pattern == "striped")
        #expect(reopened.added == 0, "the item itself isn't added")
        var fresh = PurchaseReviewState(card: card, isMember: false, me: "person.heather")
        fresh.cardID = "another"
        fresh.restore(draft)
        #expect(fresh.step == .owner, "a draft only restores its own card")
    }
}
