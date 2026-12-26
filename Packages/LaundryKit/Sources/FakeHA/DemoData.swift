import CoreGraphics
import Foundation
import ImageIO
import LaundryAPI
import UniformTypeIdentifiers

/// A made-up household for demo mode, screenshots and UI tests.
public enum DemoData {
    /// 1.9 screenshots (`-demoToken`): a long-lived token, masked as "••••••abcd" in Settings.
    public static let longLivedToken = "demo-long-lived-token-abcd"

    public static let persons = [
        Person(entityID: "person.alex", name: "Alex"),
        Person(entityID: "person.sam", name: "Sam"),
        Person(entityID: "person.riley", name: "Riley"),
    ]

    public static let zones: [Zone] = [
        Zone(id: "bin_darks", type: ZoneType.washBin, name: "Darks", color: [40, 40, 160], lightEntity: "light.bin_darks", order: 0),
        Zone(id: "bin_lights", type: ZoneType.washBin, name: "Lights & whites", color: [255, 255, 255], order: 1),
        Zone(id: "bin_colors", type: ZoneType.washBin, name: "Colors", color: [255, 160, 0], order: 2),
        Zone(id: "bin_reds", type: ZoneType.washBin, name: "Reds", color: [255, 0, 0], order: 3),
        Zone(id: "bin_delicates", type: ZoneType.washBin, name: "Delicates", color: [255, 105, 180], order: 4),
        Zone(id: "dry_dryer", type: ZoneType.dryType, name: "Dryer", color: [255, 120, 0], order: 0),
        Zone(id: "dry_hang", type: ZoneType.dryType, name: "Hang rod", color: [0, 200, 255], order: 1),
        Zone(id: "dry_flat", type: ZoneType.dryType, name: "Lay flat", color: [120, 255, 120], order: 2),
        Zone(id: "dry_low", type: ZoneType.dryType, name: "Dryer low", color: [255, 200, 120], order: 3),
    ]

    struct Item {
        var name: String
        var owner: String
        var bin: String
        var dry: String
        var state: String
        var location: String?
        var type: String
        var subtype: String
        var colors: [String]
        var pattern = "solid"
        var sleeve: String? = nil
        var material: [String] = ["cotton"]
        var seasons: [String] = ["spring", "fall"]
        var occasions: [String] = ["casual"]
        var formality = 2
        var warmth = 3
        var size: String? = "M"
        var brand: String? = nil
        var store: String? = nil
        var price: Double? = nil
        var wearFor = "any"
        var uniform = false
        var photo = true
        var lastSeenDaysAgo: Double = 1
        var dryingHoursAgo: Double? = nil
        var needsReview = false
    }

    public static var garmentCount: Int { items.count + 1 }  // + the untagged scarf

    static let items: [Item] = [
        Item(name: "Navy cardigan", owner: "person.alex", bin: "bin_darks", dry: "dry_flat", state: "put_away", location: "closet_1",
             type: "top", subtype: "cardigan", colors: ["navy"], sleeve: "long", material: ["wool"], seasons: ["fall", "winter"],
             occasions: ["work", "casual"], formality: 3, warmth: 4, brand: "Northfold", store: "Northfold", price: 89),
        Item(name: "White oxford shirt", owner: "person.alex", bin: "bin_lights", dry: "dry_hang", state: "put_away", location: "closet_1",
             type: "top", subtype: "button-down", colors: ["white"], sleeve: "long", occasions: ["work"], formality: 4, warmth: 2,
             size: "15.5", brand: "Harbor & Co"),
        Item(name: "Dark wash jeans", owner: "person.alex", bin: "bin_darks", dry: "dry_hang", state: "in_wash", location: "laundry",
             type: "bottom", subtype: "jeans", colors: ["navy", "blue"], material: ["denim"], seasons: ["spring", "fall", "winter"],
             size: "32x30", lastSeenDaysAgo: 0.1),
        Item(name: "Black merino tee", owner: "person.alex", bin: "bin_darks", dry: "dry_flat", state: "in_wash", location: "laundry",
             type: "top", subtype: "t-shirt", colors: ["black"], sleeve: "short", material: ["wool"], lastSeenDaysAgo: 0.2),
        Item(name: "Grey hoodie", owner: "person.sam", bin: "bin_darks", dry: "dry_dryer", state: "drying", location: "laundry",
             type: "top", subtype: "hoodie", colors: ["grey"], sleeve: "long", material: ["fleece"], seasons: ["fall", "winter"],
             occasions: ["casual", "lounge"], formality: 1, warmth: 4, size: "L", lastSeenDaysAgo: 0.15, dryingHoursAgo: 3),
        Item(name: "Striped linen shirt", owner: "person.sam", bin: "bin_colors", dry: "dry_hang", state: "drying", location: "laundry",
             type: "top", subtype: "button-down", colors: ["light blue", "white"], pattern: "striped", sleeve: "short",
             material: ["linen"], seasons: ["summer"], formality: 2, warmth: 1, lastSeenDaysAgo: 0.05, dryingHoursAgo: 1),
        Item(name: "Olive chinos", owner: "person.sam", bin: "bin_colors", dry: "dry_hang", state: "put_away", location: "closet_2",
             type: "bottom", subtype: "chinos", colors: ["olive"], occasions: ["work", "casual"], formality: 3, size: "34"),
        Item(name: "Red flannel", owner: "person.sam", bin: "bin_reds", dry: "dry_dryer", state: "in_wash", location: "laundry",
             type: "top", subtype: "button-down", colors: ["red", "black"], pattern: "plaid", sleeve: "long",
             seasons: ["fall", "winter"], warmth: 4, size: "L", lastSeenDaysAgo: 0.3),
        Item(name: "Uniform polo", owner: "person.sam", bin: "bin_darks", dry: "dry_hang", state: "put_away", location: "closet_2",
             type: "top", subtype: "polo", colors: ["navy"], sleeve: "short", material: ["polyester"], occasions: ["work"],
             formality: 3, size: "L", brand: "Blauer", store: "Blauer", price: 42, wearFor: "work", uniform: true),
        Item(name: "Floral sundress", owner: "person.riley", bin: "bin_delicates", dry: "dry_hang", state: "put_away", location: "closet_2",
             type: "dress", subtype: "sundress", colors: ["yellow", "white"], pattern: "floral", sleeve: "sleeveless",
             material: ["rayon"], seasons: ["summer"], occasions: ["casual", "formal"], formality: 3, warmth: 1, size: "S"),
        Item(name: "Pink leggings", owner: "person.riley", bin: "bin_colors", dry: "dry_flat", state: "put_away", location: "closet_2",
             type: "activewear", subtype: "athletic leggings", colors: ["pink"], material: ["spandex blend"],
             occasions: ["workout"], formality: 1, size: "S", wearFor: "athletic"),
        Item(name: "Cream cable sweater", owner: "person.riley", bin: "bin_delicates", dry: "dry_flat", state: "in_wash", location: "laundry",
             type: "top", subtype: "sweater", colors: ["cream"], pattern: "other", sleeve: "long", material: ["wool"],
             seasons: ["winter"], warmth: 5, size: "S", lastSeenDaysAgo: 0.4),
        Item(name: "Rain shell", owner: "person.alex", bin: "bin_colors", dry: "dry_hang", state: "put_away", location: "closet_1",
             type: "outerwear", subtype: "rain shell", colors: ["green"], sleeve: "long", material: ["nylon"],
             occasions: ["outdoor"], warmth: 2, lastSeenDaysAgo: 21),
        Item(name: "Wool socks", owner: "person.riley", bin: "bin_darks", dry: "dry_dryer", state: "put_away", location: "closet_2",
             type: "socks", subtype: "crew socks", colors: ["grey"], material: ["wool"], seasons: ["winter"], warmth: 4,
             size: nil, photo: false, lastSeenDaysAgo: 18),
        Item(name: "Burgundy blouse", owner: "person.alex", bin: "bin_reds", dry: "dry_hang", state: "put_away", location: "closet_1",
             type: "top", subtype: "blouse", colors: ["burgundy"], sleeve: "three-quarter", material: ["silk"],
             occasions: ["work", "formal"], formality: 4, warmth: 2, size: "M", photo: false, needsReview: true),
        Item(name: "Tan trench coat", owner: "person.sam", bin: "bin_colors", dry: "dry_hang", state: "new", location: nil,
             type: "outerwear", subtype: "coat", colors: ["tan"], sleeve: "long", material: ["cotton"],
             occasions: ["work", "outdoor"], formality: 4, warmth: 3, size: "L", lastSeenDaysAgo: 2, needsReview: true),
    ]

    /// A server seeded with the demo household.
    public static func server(now: Date = .now, admin: Bool = true) async -> FakeHAServer {
        var meta = SnapshotMeta(
            missingAfterDays: 14, entryID: "demo", version: "0.2.3",
            stationHealth: [
                StationHealth(station: Station.laundry, configured: true, online: true, lastTap: iso(now, hoursAgo: 0.5)),
                StationHealth(station: Station.closet1, configured: true, online: true, lastTap: iso(now, hoursAgo: 20)),
                StationHealth(station: Station.closet2, configured: true, online: false, lastTap: iso(now, hoursAgo: 72)),
            ],
            owners: [
                "person.sam": OwnerSettings(workLabel: "Work", schedule: FakeHAServer.defaultSchedule),
                // v0.3: Alex opted in to fit questions and the pile reminder.
                "person.alex": OwnerSettings(workLabel: "Office", fitEnabled: true,
                                             pileReminder: PileReminder(enabled: true, time: "20:00"),
                                             schedule: DaySchedule(source: "schedule", shiftStart: "08:00", deliver: "morning", morning: "07:00",
                                                                   shiftHours: 9, evening: "21:00")),
                "person.riley": OwnerSettings(workLabel: "School", child: false, schedule: FakeHAServer.defaultSchedule),
            ],
            wardrobe: WardrobeInfo(enabled: true, aiEntity: "ai_task.demo", currency: "USD", photoLimit: 8),
            taxonomy: Taxonomy.standard,
            purchases: PurchasesInfo(
                connected: true, provider: "gmail", stores: 6, lastCheck: iso(now, hoursAgo: 0.4),
                uniformOffers: [UniformOffer(storeKey: "blauer", store: "Blauer", count: 1)]
            ),
            persons: persons
        )
        meta.weather = WeatherSource(entity: "weather.home", name: "Home", available: true, hourly: true, twiceDaily: true)
        meta.units = .us  // v0.3.30: a US home, as in the panel's screenshots
        let server = FakeHAServer(meta: meta, clock: { now })
        // Credentials.demo. Alex's HA user is linked to their person (as a real install's admin
        // usually is), so `data.me` and the 0.3.15 flow are Alex's.
        await server.addUser(.init(token: "demo", role: .admin, owner: "person.alex", name: "Alex"))
        await server.addUser(.init(token: "sam-token", role: .member, owner: "person.sam", name: "Sam"))
        await server.addUser(.init(token: "member-token", role: .member, owner: "person.riley"))

        var garments: [Garment] = []
        for (index, item) in items.enumerated() {
            let id = "g\(index + 1)"
            var description = GarmentDescription()
            description.type = item.type
            description.subtype = item.subtype
            description.colors = item.colors.map { NamedColor(name: $0, hex: Taxonomy.colorHex($0)) }
            description.pattern = item.pattern
            description.sleeveLength = item.sleeve
            description.material = item.material
            description.formality = item.formality
            description.warmth = item.warmth
            description.seasons = item.seasons
            description.occasions = item.occasions
            description.summary = item.needsReview ? nil : "\(item.colors.first?.capitalized ?? "") \(item.subtype) in \(item.material.first ?? "cotton")."
            var provenance = Dictionary(uniqueKeysWithValues: Taxonomy.detailFields.map { ($0, "ai") })
            provenance["colors"] = "user"
            var taps: [RecentTap] = [RecentTap(time: iso(now, hoursAgo: item.lastSeenDaysAgo * 24 + 30), station: Station.laundry, event: "in_wash")]
            if let hours = item.dryingHoursAgo {
                taps.append(RecentTap(time: iso(now, hoursAgo: hours), station: Station.laundry, event: "drying"))
            }
            if item.state == "put_away", let closet = item.location {
                taps.append(RecentTap(time: iso(now, hoursAgo: item.lastSeenDaysAgo * 24), station: closet, event: "put_away"))
            }
            let photos = item.photo ? ["\(id)a.jpg"] : []
            garments.append(Garment(
                id: id, uids: [uid(index)], name: item.name, owner: item.owner, washBin: item.bin, dryType: item.dry,
                notes: index == 0 ? "Hand wash only." : "", photos: photos, state: item.state, location: item.location,
                lastSeen: LastSeen(time: iso(now, hoursAgo: item.lastSeenDaysAgo * 24), station: item.location),
                created: iso(now, hoursAgo: 24 * 60), recentTaps: taps,
                brand: item.brand, size: item.size.map { GarmentSize(label: $0, system: "letter") },
                purchase: item.store.map { PurchaseInfo(store: $0, purchasedOn: "2026-09-14", price: item.price, currency: "USD", source: "email") },
                description: description, descriptionProvenance: provenance,
                descriptionConfidence: Dictionary(uniqueKeysWithValues: Taxonomy.detailFields.map { ($0, item.needsReview ? 0.55 : 0.92) }),
                descriptionAI: ["type": .string(item.type), "subtype": .string(item.subtype)],
                descriptionModel: "ai_task.demo", wearFor: item.wearFor, uniform: item.uniform, needsReview: item.needsReview
            ))
            if item.photo, let jpeg = swatch(colors: item.colors, pattern: item.pattern, seed: index) {
                await server.setPhoto("\(id)a.jpg", data: jpeg)
                await server.setPhoto("\(id)a.thumb.jpg", data: jpeg)
            }
        }
        let cards = [
            PurchaseCard(id: "c1", store: "Northfold", storeKey: "northfold", orderRef: "NF-20931", orderDate: "2026-11-20",
                         currency: "USD", name: "Merino crew sweater", brand: "Northfold", color: "Charcoal", size: "M",
                         quantity: 1, unitPrice: 89, created: iso(now, hoursAgo: 150),
                         reviewFields: ReviewFields(["material": ReviewField(value: "100% merino wool", source: "email"),
                                                     "care": ReviewField(value: "Hand wash cold, dry flat", source: "email")])),
            PurchaseCard(id: "c2", store: "Old Navy", storeKey: "old_navy", orderRef: "ON-55102", orderDate: "2026-11-24",
                         currency: "USD", name: "Kids' fleece joggers", brand: "Old Navy", color: "Heather grey", size: "S (6-7)",
                         quantity: 2, unitPrice: 19.99, created: iso(now, hoursAgo: 60), suggestedOwner: "person.riley",
                         history: [PurchaseEntry(id: "p1", orderRef: "ON-51877", orderDate: "2026-10-02", store: "Old Navy", unitPrice: 17.99, currency: "USD", quantity: 1),
                                   PurchaseEntry(id: "p2", orderRef: "ON-55102", orderDate: "2026-11-24", store: "Old Navy", unitPrice: 19.99, currency: "USD", quantity: 1)]),
            PurchaseCard(id: "c3", store: "Target", storeKey: "target", orderRef: "TGT-88213", orderDate: "2026-11-25",
                         currency: "USD", name: "Ribbed tank top", brand: "A New Day", color: "White", size: "S",
                         quantity: 1, unitPrice: 10, created: iso(now, hoursAgo: 30), cut: "slim", owner: "person.riley"),
            PurchaseCard(id: "c4", status: "dismissed", store: "Target", storeKey: "target", orderRef: "TGT-80110",
                         orderDate: "2026-10-30", currency: "USD", name: "Phone charger", quantity: 1, unitPrice: 15,
                         statusChanged: iso(now, hoursAgo: 400)),
            PurchaseCard(id: "c5", status: "matched", store: "Blauer", storeKey: "blauer", orderRef: "BL-1182",
                         orderDate: "2026-09-14", currency: "USD", name: "Uniform polo", brand: "Blauer", size: "L",
                         quantity: 1, unitPrice: 42, garmentID: "g9", uniformSupplier: true),
        ]
        // v0.2.8: a wardrobe-only garment (no tag), clean, worn twice.
        garments.append(Garment(id: "g17", uids: [], name: "Silk scarf", owner: "person.alex", washBin: "bin_delicates",
                                dryType: "dry_flat", state: GarmentState.putAway.rawValue, created: iso(now, hoursAgo: 48),
                                stateSource: "manual", stateUpdated: iso(now, hoursAgo: 30), stateConfidence: 1,
                                wearCount: 2, lastWorn: iso(now, hoursAgo: 26)))
        await server.seed(
            zones: zones, garments: garments,
            unknownTags: [UnknownTag(uid: "04C7D2E91A5B80", firstSeen: iso(now, hoursAgo: 5), lastSeen: iso(now, hoursAgo: 5),
                                     station: Station.laundry, count: 1)],
            cards: cards
        )
        // The demo shows everything the app can do, v0.3.31 features included.
        await server.setIntegrationVersion("0.3.31")
        await server.setMinClient(1)
        await server.setAPIVersionsSupported([1])
        await server.setCapabilities(capabilities)
        await seedV3(server, now: now)
        return server
    }

    /// Every capability Laundry Hub 0.3.31 lists with the wardrobe and purchases on.
    public static let capabilities = capabilities0330 + [Capability.flowWearing]

    /// What 0.3.30 listed (what someone has on counted as on the Standby pile).
    public static let capabilities0330 = capabilities0329 + [Capability.weatherUnits]

    /// What 0.3.29 listed (weather always in °C and km/h).
    public static let capabilities0329 = capabilities0328 + [Capability.garmentStructured]

    /// What 0.3.28 listed (the garment page's old pickers).
    public static let capabilities0328 = capabilities0321 + [Capability.wearingToday]

    /// What 0.3.21 listed (no "what I'm wearing" pick).
    public static let capabilities0321 = capabilities0320 + [Capability.cleanToCloset]

    /// What 0.3.20 listed.
    public static let capabilities0320 = capabilities0319 + [Capability.closetPeople, Capability.standbyManual]

    /// What 0.3.19 listed (closets and bins managed in the app; no closet people, no standby by hand).
    public static let capabilities0319 = capabilities0318 + [Capability.manageClosets, Capability.manageBins]

    /// What 0.3.18 listed (the `v0318` scenario: two fixed closets, no bin management).
    public static let capabilities0318 = capabilities0317 + [
        Capability.reviewSuggestions, Capability.structuredReview, Capability.careSymbols, Capability.purchaseReread,
    ]

    /// What 0.3.17 listed (the `v0317` scenario: plain text boxes in the purchase review).
    public static let capabilities0317 = capabilities0316 + [Capability.ifRevAll]

    /// What 0.3.16 listed (the `v0316` scenario: later writes refuse `if_rev`).
    public static let capabilities0316 = capabilities0315 + [Capability.purchasePrefill]

    /// What 0.3.15 listed (the `v0315` scenario: no per-card purchase review).
    public static let capabilities0315 = capabilities0314 + [Capability.flow]

    /// What 0.3.14 listed (the `v0314` scenario: no progress flow).
    public static let capabilities0314 = capabilities0313 + [Capability.drySetByHand, Capability.cleanCounts]

    /// What 0.3.13 listed (the `v0313` scenario: no "Done, I set it", clean count from the sensor).
    public static let capabilities0313 = capabilities039 + [
        Capability.assignUnowned, Capability.calibrateDrying, Capability.careUndo, Capability.remoteStartAdmin,
        Capability.powerCandidates,
    ]

    /// What 0.3.9 listed (the `v039` scenario: before Undo-learned, admin remote start and the picker).
    public static let capabilities039 = capabilities038 + [
        Capability.washerPause, Capability.washerFallback, Capability.cleanToPutAway, Capability.tryonAssign,
    ]

    /// What 0.3.8 listed (the `v038` scenario: the app's fallbacks for older servers).
    public static let capabilities038 = [
        Capability.phoneTap, Capability.changes, Capability.ifRev, Capability.urlImport, Capability.aiDescribe,
        Capability.purchases, Capability.memberEnroll, Capability.purchaseGroups, Capability.purchaseAssign,
        Capability.untaggedGarments, Capability.wearLog, Capability.wearTracking, Capability.fit, Capability.suggestions,
        Capability.donateSell, Capability.tryons, Capability.smartAdd, Capability.careSuggest, Capability.careFields,
        Capability.washSettings, Capability.washerLink, Capability.loads,
    ]

    /// v0.3 data every demo has: wears, cost per wear, a sold scarf, and two returns.
    static func seedV3(_ server: FakeHAServer, now: Date) async {
        await server.externalEdit("g1") { g in  // Navy cardigan: worn often, from a store page
            g.wearCount = 6
            g.lastWorn = iso(now, hoursAgo: 50)
            g.v3.costPerWear = 14.83
            g.v3.washCount = 3
            g.v3.care = "Hand wash cold. Dry flat."
            g.v3.labelDetails = GarmentLabelDetails(careSymbols: ["hand", "nobleach", "notumble", "flat", "ilow"])
            g.purchase?.productURL = "https://northfold.example/products/navy-cardigan"
            g.v3.stylingNotes = "Open over a white tee with straight-leg jeans"
            g.v3.styledWith = ["white tee", "straight-leg jeans"]
            g.v3.relatedItems = [
                RelatedItem(name: "Merino crew sweater", url: "https://northfold.example/products/merino-crew", price: 89,
                            kind: "pairs_with"),
                RelatedItem(name: "Shawl-collar cardigan", url: "https://northfold.example/products/shawl", price: 120,
                            kind: "similar", ownedLike: OwnedRef(id: "g15", name: "Burgundy blouse")),
            ]
            g.v3.styledOwned = [OwnedRef(id: "g3", name: "Dark wash jeans", descriptor: "straight-leg jeans")]
        }
        await server.externalEdit("g2") { g in g.wearCount = 2; g.lastWorn = iso(now, hoursAgo: 24 * 40) }
        await server.externalEdit("g13") { g in g.wearCount = 0 }
        await server.seedTryons([
            TryOn(id: "t1", owner: "person.alex", at: iso(now, hoursAgo: 24 * 16), source: "card", store: "Old Navy",
                  storeKey: "old_navy", orderRef: "ON-99812", name: "Wow Jeans", brand: "Old Navy", size: "M", price: 34.99,
                  currency: "USD", outcome: "returning", reasons: ["too_small"]),
            TryOn(id: "t2", owner: "person.alex", at: iso(now, hoursAgo: 24 * 30), source: "garment", store: "J.Crew",
                  name: "Linen blazer", brand: "J.Crew", size: "S", price: 59, currency: "USD", outcome: "refunded",
                  reasons: ["quality"], refund: Refund(amount: 59, currency: "USD", at: iso(now, hoursAgo: 24 * 20))),
        ])
    }

    /// Screenshot and UI-test states (`-demoV3 suggestions,fit,…`).
    public static func applyScenario(_ names: [String], to server: FakeHAServer, now: Date = .now) async {
        for name in names {
            switch name {
            case "suggestions":
                await server.setSuggestion(Suggestion(
                    owner: "person.alex", date: FakeHAServer.dayFormatter.string(from: now), dayType: "work", context: "work",
                    weather: Weather(temperatureC: 9, condition: "cloudy", warmth: 4, rain: false, highC: 11, lowC: 4,
                                     precipChance: 20, windKmh: 12, layer: true, source: "forecast"),
                    outfits: [
                        Outfit(id: "o1", garmentIDs: ["g1", "g2"], source: "ai", note: "Easy and warm", score: 1.42, styled: true),
                        Outfit(id: "o2", garmentIDs: ["g13"], source: "ai", wildcard: true, note: "Haven't worn in a while", score: 0.8),
                    ], generatedAt: iso(now, hoursAgo: 1), windowLabel: "Shift 08:00–17:00 shift length"), for: "person.alex")
            case "fit":
                await server.externalEdit("g15") { g in  // Burgundy blouse
                    g.v3.fitQuestion = FitQuestion(askedAt: iso(now, hoursAgo: 2), kind: "tightness", reason: "first_wear",
                                                   stage: "tightness", text: "How's the fit on the Burgundy blouse lately?",
                                                   lengthLabel: "sleeves")
                }
            case "stillwant":
                await server.externalEdit("g13") { g in  // Rain shell
                    g.v3.skipCount = 8
                    g.v3.stillWant = StillWant(askedAt: iso(now, hoursAgo: 3), skips: 8, eligibleDays: 130)
                }
            case "out":
                await server.externalEdit("g2") { g in  // White oxford shirt, out since this morning
                    g.state = GarmentState.wearing.rawValue
                    g.location = nil
                    g.v3.out = OutInfo(since: iso(now, hoursAgo: 5), pile: false, wearLogged: false)
                }
            case "drafts":
                await server.seedDrafts(names: ["Grey crew sweater", "Black jeans", "Striped tee"], owner: "person.alex")
            case "linkBusy":
                await server.simulateLinkSession(garmentID: "g12", by: "Sam", token: "sam-token")
            case "unowned":
                // v0.3.10: three garments nobody owns yet.
                for id in ["g5", "g10", "g16"] { await server.externalEdit(id) { $0.owner = nil } }
            case "listing":
                await server.externalEdit("g13") { g in
                    g.lifecycle = Lifecycle.forSale.rawValue
                    g.v3.listing = Listing(title: "Rain shell, size M", text: "Lightweight, packable rain shell. Worn a handful of times.",
                                           price: 25, currency: "USD", method: "local")
                }
            case "care":
                // v0.3.7: three garments whose care is still a suggestion; one already in the wash.
                await server.markCareToConfirm("g16", washBin: "bin_colors", dryType: "dry_hang", confidence: 0.82, source: "ai",
                                               reasons: ["tan", "cotton"])
                await server.markCareToConfirm("g12", washBin: "bin_delicates", dryType: "dry_flat", confidence: 0.6,
                                               reasons: ["wool", "care label"])
                await server.markCareToConfirm("g17", washBin: "bin_delicates", dryType: "dry_flat", confidence: 0.9, source: "rule",
                                               reasons: ["your care rule"])
                await server.seedCareRule(FakeCareRule(id: "rule1", key: .init(color: "red", material: "cotton", kind: "top"),
                                                       washBin: "bin_reds", dryType: "dry_hang", uses: 3, example: "Red tee"))
            case "load":
                // v0.3.8: Darks holds a mix: hang, lay flat, the dryer and the low dryer.
                for id in ["g5", "g14"] {
                    await server.externalEdit(id) { g in
                        g.state = GarmentState.inWash.rawValue
                        g.location = Station.laundry
                        g.washBin = "bin_darks"
                    }
                }
                await server.externalEdit("g14") { g in g.dryType = "dry_low" }
                await server.setWasher { w in w.combo = true }
            case "loadRunning":
                await applyScenario(["load"], to: server, now: now)
                _ = try? await server.handle(.loadStart("bin_darks"), user: .init(token: "demo", role: .admin, name: "Alex"))
            case "washer":
                // Heather's Samsung washer-dryer, linked, remote start allowed.
                await server.setWasher { w in
                    let samsung = FakeWasherDevice.samsung
                    w.mode = "device"
                    w.deviceID = samsung.device.id
                    w.deviceName = samsung.device.name
                    w.profile = samsung.detect.profile
                    w.profileName = samsung.detect.profileName
                    w.roles = samsung.detect.roles
                    w.combo = true
                    w.remoteStart = true
                }
                await server.setMachineStatus(WasherStatus(running: false, phase: "idle", job: "none"), remoteControl: true)
            case "washerRunning":
                // A Darks load on the linked washer, started remotely: Pause is offered.
                await applyScenario(["washer", "load"], to: server, now: now)
                _ = try? await server.handle(.loadStart("bin_darks", confirmRemoteStart: true),
                                             user: .init(token: "demo", role: .admin, name: "Alex"))
            case "v039":
                // A 0.3.9 server: phone-tap Undo re-confirms, everyone is asked before Start load.
                await server.setIntegrationVersion("0.3.9")
                await server.setCapabilities(capabilities039)
            case "wearing":
                // v0.3.28: Alex has the oxford shirt and the jeans on; the cardigan waits on the pile.
                await server.externalEdit("g1") { g in
                    g.state = GarmentState.wearing.rawValue
                    g.location = nil
                    g.v3.out = OutInfo(since: iso(now, hoursAgo: 30), pile: true, wearLogged: true)
                }
                _ = try? await server.handle(.setWearing(owner: "person.alex", ["g2", "g3"]),
                                             user: .init(token: "demo", role: .admin, name: "Alex"))
            case "standby":
                await server.externalEdit("g1") { g in
                    g.state = GarmentState.wearing.rawValue
                    g.location = nil
                    g.v3.out = OutInfo(since: iso(now, hoursAgo: 30), pile: true, wearLogged: true)
                }
            case "v0321":
                await server.setIntegrationVersion("0.3.21")
                await server.setCapabilities(capabilities0321)
            case "v0318":
                await server.setIntegrationVersion("0.3.18")
                await server.setCapabilities(capabilities0318)
            case "v0317":
                await server.setIntegrationVersion("0.3.17")
                await server.setCapabilities(capabilities0317)
            case "v0316":
                await server.setIntegrationVersion("0.3.16")
                await server.setCapabilities(capabilities0316)
            case "v0315":
                await server.setIntegrationVersion("0.3.15")
                await server.setCapabilities(capabilities0315)
            case "order":
                // v0.3.16: a second item in the Northfold order (same order_key as the sweater).
                await server.seedCards([
                    PurchaseCard(id: "c6", store: "Northfold", storeKey: "northfold", orderRef: "NF-20931", orderDate: "2026-11-20",
                                 currency: "USD", name: "Wool hiking socks", brand: "Northfold", color: "Forest green",
                                 size: "L", quantity: 1, unitPrice: 18, created: iso(now, hoursAgo: 150),
                                 reviewFields: ReviewFields(["material": ReviewField(value: "80% wool, 20% nylon", source: "email")])),
                ])
            case "v0314":
                await server.setIntegrationVersion("0.3.14")
                await server.setCapabilities(capabilities0314)
            case "flow":
                // Alex's garments in every step, like the panel's 37-flow: one on the standby pile,
                // one drying and one clean at the laundry (to put away).
                var mine: [Garment] = []
                for g in await server.garments.values.sorted(by: { $0.name < $1.name })
                where g.owner == "person.alex" && g.isActive {
                    if await !server.isMissing(g) { mine.append(g) }  // no "Missing" badge in the shots
                }
                let closet = mine.filter { $0.state == GarmentState.putAway.rawValue && $0.location != Station.laundry }
                if closet.count >= 3 {
                    await server.externalEdit(closet[0].id) { $0.state = GarmentState.wearing.rawValue; $0.location = nil }
                    await server.externalEdit(closet[1].id) { $0.state = GarmentState.drying.rawValue; $0.location = Station.laundry }
                    await server.externalEdit(closet[2].id) { $0.location = Station.laundry }
                }
            case "v0313":
                await server.setIntegrationVersion("0.3.13")
                await server.setCapabilities(capabilities0313)
            case "noWasher":
                // Find washer finds nothing that looks like a washer.
                await server.setWasherDevices([])
            case "power":
                // Power sensor mode on the SPAN circuit.
                await server.setWasher { w in
                    w.mode = "power"
                    w.powerEntity = "sensor.span_panel_laundry_power"
                    w.powerThreshold = 15
                }
            case "v038":
                // A 0.3.8 server: no pause, fallback, clean sensor or "Whose was this?".
                await server.setIntegrationVersion("0.3.8")
                await server.setCapabilities(capabilities038)
            case "washerGone":
                await applyScenario(["washer"], to: server, now: now)
                await server.washerDisappeared()
            default: break
            }
        }
    }

    /// Deterministic 7-byte UIDs.
    public static func uid(_ index: Int) -> String {
        String(format: "04A1B2%02X%02X%02X80", (index * 37) & 0xFF, (index * 91 + 13) & 0xFF, (index * 53 + 7) & 0xFF)
    }

    static func iso(_ now: Date, hoursAgo: Double) -> String {
        HADate.string(now.addingTimeInterval(-hoursAgo * 3600))
    }

    // MARK: Swatch photos

    /// A soft "fabric" image in the garment's colours (no real photos ship).
    public static func swatch(colors: [String], pattern: String, seed: Int, size: Int = 480) -> Data? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rgb = colors.map { rgbComponents(Taxonomy.colorHex($0)) }
        let base = rgb.first ?? (0.6, 0.6, 0.6)
        let accent = rgb.count > 1 ? rgb[1] : (base.0 * 0.8, base.1 * 0.8, base.2 * 0.8)
        let s = CGFloat(size)
        // Backdrop: linen
        ctx.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.93, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        // Garment silhouette (a folded square with a shadow)
        let rect = CGRect(x: s * 0.14, y: s * 0.14, width: s * 0.72, height: s * 0.72)
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: 0, alpha: 0.25))
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 26, cornerHeight: 26, transform: nil))
        ctx.setFillColor(CGColor(red: base.0, green: base.1, blue: base.2, alpha: 1))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 26, cornerHeight: 26, transform: nil))
        ctx.clip()
        ctx.setFillColor(CGColor(red: accent.0, green: accent.1, blue: accent.2, alpha: 0.85))
        switch pattern {
        case "striped":
            for x in stride(from: rect.minX, to: rect.maxX, by: 36) { ctx.fill(CGRect(x: x, y: rect.minY, width: 14, height: rect.height)) }
        case "plaid", "checked":
            for x in stride(from: rect.minX, to: rect.maxX, by: 48) { ctx.fill(CGRect(x: x, y: rect.minY, width: 16, height: rect.height)) }
            for y in stride(from: rect.minY, to: rect.maxY, by: 48) { ctx.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 16)) }
        case "floral":
            var r = UInt64(seed + 7)
            for _ in 0..<14 {
                r = r &* 6364136223846793005 &+ 1442695040888963407
                let x = rect.minX + CGFloat(r % UInt64(rect.width))
                let y = rect.minY + CGFloat((r >> 16) % UInt64(rect.height))
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: 26, height: 26))
            }
        default:
            // Knit texture: faint diagonal lines
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.08))
            ctx.setLineWidth(3)
            for d in stride(from: -s, to: s, by: 12) {
                ctx.move(to: CGPoint(x: rect.minX + d, y: rect.minY))
                ctx.addLine(to: CGPoint(x: rect.minX + d + rect.height, y: rect.maxY))
            }
            ctx.strokePath()
        }
        // Fold line and collar hint
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.12))
        ctx.setLineWidth(4)
        ctx.move(to: CGPoint(x: rect.minX, y: rect.midY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        ctx.strokePath()
        ctx.restoreGState()

        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func rgbComponents(_ hex: String) -> (CGFloat, CGFloat, CGFloat) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0x9E9E9E
        return (CGFloat((value >> 16) & 0xFF) / 255, CGFloat((value >> 8) & 0xFF) / 255, CGFloat(value & 0xFF) / 255)
    }
}
