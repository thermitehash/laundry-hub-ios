import Foundation
import Testing
@testable import LaundryAPI

/// The v0.3.0–v0.3.4 shapes from docs/app-api.md, decoded leniently.
@Suite("Server v0.3 shapes")
struct V3DecodingTests {
    func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static let garment = """
    {"id": "01JD", "uids": ["04A1"], "name": "Red sweater", "owner": "person.heather", "wash_bin": "reds", "dry_type": "flat",
     "state": "wearing", "location": null, "wear_count": 4, "last_worn": "2026-11-29T08:10:00+00:00",
     "out": {"since": "2026-11-29T07:50:00+00:00", "pile": false, "wear_logged": true},
     "wash_count": 3, "cost_per_wear": 12.5,
     "fit_question": {"asked_at": "2026-11-29T08:00:00+00:00", "kind": "tightness", "reason": "first_wear",
                      "stage": "tightness", "text": "How's the fit on the Red sweater lately?", "length_label": "sleeves"},
     "fit_hints": ["shrinkage"], "retire_suggested": false, "length_label": "sleeves", "fit": {"score": 82, "confidence": 0.4},
     "skip_count": 2, "last_suggested": null, "still_want": {"asked_at": "2026-11-29T08:00:00+00:00", "skips": 8, "eligible_days": 130},
     "listing": {"title": "Red sweater, size M", "text": "Gently worn.", "price": 14, "currency": "USD", "method": "local"},
     "sale_price": null, "lifecycle": "for_sale", "lifecycle_changed": "2026-11-29T08:00:00+00:00",
     "care": "Machine wash cold.", "styling_notes": "Cuffed at the ankle", "styled_with": ["fitted tee"],
     "related_items": [{"name": "Ferrosi Hoodie", "url": "https://x/h", "image": null, "price": 129.0, "currency": null,
                        "kind": "pairs_with", "owned_like": {"id": "g2", "name": "Grey hoodie"}},
                       {"name": 7}],
     "styled_owned": [{"descriptor": "wide-leg trousers", "id": "g3", "name": "Linen trousers"}],
     "tryon": null, "tried_before": {"tryon_id": "t1", "at": "2026-10-01", "size": "M", "outcome": "returned", "reasons": ["too_small"]},
     "something_newer": {"a": 1}}
    """

    @Test func garmentCarriesEveryV3Field() throws {
        let g = try decode(Garment.self, Self.garment)
        #expect(g.garmentState == .wearing && g.isOut && g.outLabel == "Wearing")
        #expect(g.v3.out?.wearLogged == true && g.outSinceText == "2026-11-29T07:50:00+00:00")
        #expect(g.locationKey == .wearing && LocationKey.wearing.label == "Out")
        #expect(g.v3.washCount == 3 && g.v3.costPerWear == 12.5)
        #expect(g.v3.fitQuestion?.text == "How's the fit on the Red sweater lately?" && g.v3.fitQuestion?.stage == "tightness")
        #expect(g.v3.fit?.score == 82 && g.v3.fitHints == ["shrinkage"])
        #expect(g.v3.stillWant?.eligibleDays == 130 && g.v3.listing?.price == 14)
        #expect(g.v3.relatedItems.count == 1, "the malformed item is skipped, not fatal")
        #expect(g.v3.relatedItems.first?.kindLabel == "Pairs with" && g.v3.relatedItems.first?.ownedLike?.name == "Grey hoodie")
        #expect(g.v3.styledOwned.first?.descriptor == "wide-leg trousers")
        #expect(g.v3.triedBefore?.text == "Tried before: size M, returned (too small)")
        #expect(!g.isActive && Lifecycle(rawValue: g.lifecycle) == .forSale)
    }

    @Test func cacheRoundTripKeepsV3() throws {
        let g = try decode(Garment.self, Self.garment)
        let again = try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(g))
        #expect(again == g)
    }

    @Test func olderGarmentHasEmptyExtras() throws {
        let g = try decode(Garment.self, #"{"id": "g1", "uids": ["04A1"], "name": "Tee", "state": "put_away", "location": "closet_1"}"#)
        #expect(g.v3 == GarmentV3() && !g.isOut && g.outLabel == nil)
    }

    @Test func suggestionStatsTryons() throws {
        let s = try decode(Suggestion.self, """
        {"owner": "person.heather", "date": "2026-11-30", "day_type": "uniform", "context": "uniform",
         "weather": {"temperature_c": 4.0, "condition": "rainy", "warmth": 5, "rain": true}, "anchor": null,
         "outfits": [{"id": "3f2a", "garment_ids": ["01J1", "01J2"], "source": "ai", "wildcard": false, "note": "Warm and dry",
                      "score": 1.42, "styled": true}], "generated_at": "2026-11-30T05:00:00+00:00"}
        """)
        #expect(s.headline(in: .metric) == "Uniform day · 4°C, rain" && s.headline(in: .us) == "Uniform day · 39°F, rain")
        #expect(s.outfits.first?.styled == true)
        let stats = try decode(WardrobeStats.self, """
        {"garments": 20, "worn_90d": 12, "unworn_90d": 8, "worn_90d_pct": 60, "unworn_ids": ["a"], "most_worn": [], "best_cost_per_wear": ["b"]}
        """)
        #expect(stats.worn90dPct == 60 && stats.bestCostPerWear == ["b"])
        let tryons = try decode(TryonSummary.self, """
        {"items": [{"id": "01J", "owner": "person.heather", "at": "2026-11-01T10:00:00+00:00", "source": "card", "card_id": "c1",
                    "garment_id": null, "store": "Old Navy", "store_key": "old_navy", "order_ref": "ON-99812", "name": "Wow Jeans",
                    "brand": "Old Navy", "size": "M", "price": 34.99, "currency": "USD", "photo": null, "product_url": null,
                    "outcome": "returning", "reasons": ["too_small"], "reason_labels": ["Too small"], "note": null,
                    "returned_at": null, "refund": null, "reminded_at": null}],
         "tried_in_store": [], "count": 1, "waiting_refund": 34.99, "refunded": 0, "overdue": 1,
         "size_notes": {"Old Navy": [{"size": "M", "outcome": "returning", "reasons": ["too_small"], "name": "Wow Jeans"}]}}
        """)
        #expect(tryons.items.first?.isOverdue(now: HADate.parse("2026-11-29T10:00:00+00:00")!) == true)
        #expect(tryons.notes(forBrand: "OLD NAVY").first?.text == "M: returning (too small)")
        #expect(TryOn.reasonLabel("fit") == "Didn't fit right" && TryOn.outcomeLabel("not_bought") == "Left in store")
    }

    @Test func smartPreviewAndEdits() throws {
        let p = try decode(SmartPreview.self, """
        {"token": "01J", "method": "store_data", "method_label": "Read from store data", "name": "Ferrosi Pants",
         "brand": "Outdoor Research", "size": {"label": "M", "system": "other"}, "sizes": ["S", "M", "L"], "size_needed": false,
         "purchase": {"store": "shop.example.com", "price": 99.0, "currency": "USD", "product_url": "https://shop.example.com/p", "source": "url"},
         "colors": [{"name": "black", "hex": "#1C1B19"}], "material": ["nylon"], "care": "Machine wash cold.",
         "styling_notes": "Cuffed", "styled_with": ["fitted tee"],
         "related_items": [{"name": "Ferrosi Hoodie", "url": "…", "image": "…", "price": 129.0, "currency": null, "kind": "similar", "owned_like": null}],
         "duplicates": {"count": 3, "text": "You have 3 black trousers", "garment_ids": ["a", "b", "c"]},
         "owner": "person.heather", "images": ["/api/laundry_hub/photos/pending/x/0?authSig=y"]}
        """)
        #expect(p.methodText == "Read from store data" && p.duplicates?.text == "You have 3 black trousers")
        var edits = SmartEdits(p)
        #expect(edits.changes(from: p).isEmpty, "unchanged → nothing sent")
        edits.brand = ""
        edits.price = "89,50"
        let changes = edits.changes(from: p)
        #expect(changes["brand"] == .null && changes["price"] == .number(89.5))
        // A screenshot preview without a method label still says how it was read.
        let shot = try decode(SmartPreview.self, #"{"token": "t", "method": "ai_screenshot", "size": "L", "material": "wool"}"#)
        #expect(shot.methodText == "Read by AI from the screenshot" && shot.size?.label == "L" && shot.material == ["wool"])
    }

    @Test func ownerSettingsNeverKeepBodyData() throws {
        let s = try decode(OwnerSettings.self, """
        {"work_label": "Office", "fit_enabled": true, "child": false, "show_fit_scores": true,
         "weight_entity": "sensor.heather_weight", "measurements": {"waist": 80, "inseam": 76},
         "notify": "notify.mobile_app_heathers_iphone", "fit_paused_until": null,
         "pile_reminder": {"enabled": true, "time": "21:30", "last_sent": null},
         "schedule": {"source": "schedule", "deliver": "before_shift", "shift_start": "07:00", "morning": "06:30"}}
        """)
        #expect(s.fitEnabled && s.showFitScores && s.hasNotifyTarget)
        #expect(s.pileReminder.hourMinute == (21, 30))
        #expect(s.schedule?.deliveryTime.map { "\($0.0):\($0.1)" } == "6:0", "an hour before a 07:00 shift")
        let stored = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        for secret in ["weight", "measurement", "waist", "inseam", "80", "76", "mobile_app"] {
            #expect(!stored.contains(secret), "\(secret) must not reach the cache")
        }
    }

    @Test func versionsAndCodes() {
        #expect(Compatibility.version("0.3.4", atLeast: "0.3.1"))
        #expect(!Compatibility.version("0.2.8", atLeast: "0.3.0"))
        #expect(Compatibility.version("0.3", atLeast: "0.3.0"))
        for code in ["link_busy", "not_out", "import_needs_screenshot", "ai_not_configured", "no_link", "unknown_outfit"] {
            #expect(Compatibility.isKnownErrorCode(code))
        }
        #expect(DaySchedule(deliver: "morning", morning: "07:15").deliveryTime.map { $0.0 * 60 + $0.1 } == 435)
        #expect(DaySchedule(shiftStart: "00:30", deliver: "before_shift").deliveryTime.map { $0.0 * 60 + $0.1 } == 23 * 60 + 30)
        #expect(DaySchedule(deliver: "off").deliveryTime == nil)
    }

    @Test func wearActionsAndPolicies() {
        #expect(TapAction(id: "wore").title(zones: []) == "Wore it")
        #expect(TapAction(id: "out").isWearAction && !TapAction(id: "put_away:closet_1").isWearAction)
        #expect(Policy.of("garment/pile_action") == .own && Policy.of("fit/answer") == .own)
        #expect(Policy.of("tryon/from_card") == .assigned && Policy.of("import/save") == .read)
        let member = Permissions(role: .member, owner: "person.alex", capabilities: ["wear_tracking", "fit", "tryons", "smart_add"],
                                 wardrobeEnabled: true)
        let mine = Garment(id: "g1", uids: [], name: "Tee", owner: "person.alex", washBin: "", dryType: "", state: "wearing")
        let theirs = Garment(id: "g2", uids: [], name: "Tee", owner: "person.sam", washBin: "", dryType: "", state: "wearing")
        #expect(member.canPileAction(mine) && !member.canPileAction(theirs))
        #expect(member.canAnswerFit(mine) && member.canSmartAdd && member.canReturn(mine))
        #expect(LaundryCommand.revFree.contains("fit/answer"))
    }

    @Test func v035ForecastAndV036Window() throws {
        let s = try decode(Suggestion.self, """
        {"owner": "person.heather", "date": "2026-11-30", "day_type": "work", "context": "work",
         "weather": {"temperature_c": 8, "condition": "rainy", "warmth": 4, "rain": true, "high_c": 11.2, "low_c": 3.6,
                     "precip_chance": 60, "wind_kmh": 30, "layer": true, "source": "forecast",
                     "window": ["2026-11-30T07:00:00-05:00", "2026-11-30T19:00:00-05:00"]},
         "outfits": [], "window_label": "Shift 07:00–19:00 shift length", "refreshed_because": "forecast"}
        """)
        #expect(s.windowText == "Forecast: Shift 07:00–19:00 shift length")
        #expect(s.weather?.details(in: .metric) == "High 11° · low 4° · 60% rain · wind 30 km/h · bring a layer")
        #expect(s.weather?.details(in: .us) == "High 52° · low 38° · 60% rain · wind 19 mph · bring a layer")
        #expect(s.weather?.window?.count == 2 && s.refreshedBecause == "forecast")
        let schedule = try decode(DaySchedule.self, #"{"deliver": "morning", "shift_hours": 12, "evening": "21:00"}"#)
        #expect(schedule.shiftHours == 12 && schedule.evening == "21:00")
        let weather = try decode(WeatherSource.self, """
        {"entity": "weather.kdec_daynight", "name": "KDEC", "available": true, "hourly": false, "twice_daily": true, "daily": true,
         "recommended": null}
        """)
        #expect(weather.forecastTypes == "Twice Daily, Daily")
    }

    @Test func v035DraftBlock() throws {
        let g = try decode(Garment.self, """
        {"id": "D1", "uids": [], "name": "Black jeans", "lifecycle": "draft",
         "draft": {"created": "2026-11-29T08:00:00+00:00", "read_by": "ai", "fields_read": ["name", "brand", "colors"],
                   "duplicates": {"count": 2, "text": "You have 2 black jeans", "garment_ids": ["a", "b"]}}}
        """)
        #expect(g.isDraft && g.v3.draft?.readText == "Read by AI: name, brand, colour")
        #expect(g.v3.draft?.duplicates?.text == "You have 2 black jeans")
    }
}
