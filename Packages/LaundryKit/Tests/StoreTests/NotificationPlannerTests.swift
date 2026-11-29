import Foundation
import LaundryAPI
import Testing
@testable import Store

/// v0.3 local notifications: what's planned, when, with which buttons, and
/// that weight, measurements and fit scores can never appear in one.
@Suite("Notification planner")
struct NotificationPlannerTests {
    static let all = Permissions(role: .admin, owner: nil,
                                 capabilities: ["wear_tracking", "fit", "suggestions", "donate_sell", "tryons"], wardrobeEnabled: true)
    static let now = HADate.parse("2026-11-29T15:00:00+00:00")!
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func garment(_ id: String, _ name: String, owner: String = "person.alex", state: String = "put_away") -> Garment {
        Garment(id: id, uids: [], name: name, owner: owner, washBin: "darks", dryType: "hang", state: state)
    }

    func input(_ garments: [Garment], settings: OwnerSettings, mode: NotificationMode = .automatic,
               suggestions: [String: Suggestion] = [:], tryons: [String: TryonSummary] = [:],
               permissions: Permissions = all) -> NotificationPlanner.Input {
        .init(garments: garments, owners: ["person.alex"], settings: ["person.alex": settings], suggestions: suggestions,
              tryons: tryons, permissions: permissions, mode: mode, now: Self.now, calendar: Self.calendar)
    }

    @Test func fitQuestionIsTheServersNeutralTextWithSevenButtons() {
        var g = garment("g1", "Red sweater")
        g.v3.fitQuestion = FitQuestion(askedAt: "2026-11-29T14:00:00+00:00", stage: "tightness",
                                       text: "How's the fit on the Red sweater lately?")
        g.v3.fit = FitScore(score: 41, confidence: 0.9)  // shown in the app only; never in a notification
        var older = garment("g2", "Blue jeans")
        older.v3.fitQuestion = FitQuestion(askedAt: "2026-11-29T15:00:00+00:00", stage: "tightness", text: "How's the fit on the Blue jeans lately?")
        let plan = NotificationPlanner.plan(input([g, older], settings: OwnerSettings(fitEnabled: true, showFitScores: true)))
        let fit = plan.filter { $0.kind == .fit }
        #expect(fit.count == 1, "one question at a time, the oldest")
        #expect(fit.first?.body == "How's the fit on the Red sweater lately?")
        #expect(fit.first?.category == NotificationCategory.fitTightness && fit.first?.at == nil)
        #expect(NotificationCategory.fitActions.map(\.title) == ["Tight", "Snug", "Just right", "Loose", "Baggy", "Skip", "Pause 30 days"])
        #expect(fit.first?.userInfo == ["garment_id": "g1", "owner": "person.alex"])
    }

    @Test func noBodyDataEverAppears() {
        var g = garment("g1", "Red sweater")
        g.v3.fitQuestion = FitQuestion(stage: "tightness", text: "How's the fit on the Red sweater lately?")
        g.v3.fit = FitScore(score: 41, confidence: 0.9)
        g.v3.out = OutInfo(since: "2026-11-27T08:00:00+00:00")
        g.state = "wearing"
        let settings = OwnerSettings(fitEnabled: true, showFitScores: true, pileReminder: PileReminder(enabled: true, time: "20:00"),
                                     schedule: DaySchedule(deliver: "morning", morning: "07:00"))
        let plan = NotificationPlanner.plan(input([g], settings: settings))
        #expect(!plan.isEmpty)
        for item in plan {
            let text = (item.title + " " + item.body + " " + item.userInfo.values.joined(separator: " ")).lowercased()
            for word in ["weight", "kg", "lb", "waist", "inseam", "measurement", "score", "41", "/ 100", "bmi"] {
                #expect(!text.contains(word), "\(item.kind): '\(word)' in '\(text)'")
            }
        }
    }

    @Test func childGetsStillFitsAndPauseStopsQuestions() {
        var g = garment("g1", "Kids' joggers")
        g.v3.fitQuestion = FitQuestion(stage: "still_fits", text: "Does the Kids' joggers still fit?")
        let child = NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: true, child: true)))
        #expect(child.first?.category == NotificationCategory.fitStillFits)
        let paused = NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: true, fitPausedUntil: "2026-12-20T00:00:00+00:00")))
        #expect(paused.isEmpty)
        let optedOut = NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: false)))
        #expect(optedOut.isEmpty, "fit is opt-in per person")
        // The details follow-up is a card in the app, not a notification.
        g.v3.fitQuestion = FitQuestion(stage: "details", text: "A bit more?")
        #expect(NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: true))).isEmpty)
    }

    @Test func pileReminderAtTheChosenTimeWithButtons() {
        var outs: [Garment] = []
        for i in 1...4 {
            var g = garment("g\(i)", "Item \(i)", state: "wearing")
            g.v3.out = OutInfo(since: "2026-11-2\(i)T08:00:00+00:00", pile: true)
            outs.append(g)
        }
        let plan = NotificationPlanner.plan(input(outs, settings: OwnerSettings(pileReminder: PileReminder(enabled: true, time: "20:30"))))
        let pile = plan.filter { $0.kind == .pile }
        #expect(pile.count == 3, "at most three, oldest first")
        #expect(pile.first?.userInfo["garment_id"] == "g1")
        #expect(pile.first?.body == "Item 1 has been out 8 days. Back to the closet, or into the laundry?")
        #expect(pile.allSatisfy { $0.at == DateComponents(hour: 20, minute: 30) && $0.category == NotificationCategory.pile })
        #expect(NotificationCategory.pileActions.map(\.title) == ["Back to closet", "To laundry"])
        let off = NotificationPlanner.plan(input(outs, settings: OwnerSettings()))
        #expect(off.isEmpty)
    }

    @Test func morningPushNamesTodaysOutfitOrOpensHome() {
        let shirt = garment("g1", "Oxford shirt"), chinos = garment("g2", "Olive chinos")
        let tomorrow = Suggestion(owner: "person.alex", date: "2026-11-30", dayType: "work", context: "work",
                                  outfits: [Outfit(id: "o1", garmentIDs: ["g1", "g2"])])
        let settings = OwnerSettings(workLabel: "Office", schedule: DaySchedule(shiftStart: "08:00", deliver: "before_shift"))
        let named = NotificationPlanner.plan(input([shirt, chinos], settings: settings, suggestions: ["person.alex": tomorrow]))
        let push = named.first { $0.kind == .suggestion }
        #expect(push?.body == "Today (office): Oxford shirt + Olive chinos")
        #expect(push?.at == DateComponents(hour: 7, minute: 0), "an hour before the shift")
        #expect(push?.category == NotificationCategory.suggestion && push?.userInfo["outfit_id"] == "o1")
        // Nothing for that day yet: a plain push that opens Home and asks there.
        let plain = NotificationPlanner.plan(input([shirt], settings: settings)).first { $0.kind == .suggestion }
        #expect(plain?.category == NotificationCategory.suggestionPlain && plain?.userInfo["open"] == "today")
        let none = NotificationPlanner.plan(input([shirt], settings: OwnerSettings(schedule: DaySchedule(deliver: "off"))))
        #expect(none.isEmpty)
    }

    @Test func returnsStillOpenAfter14Days() {
        let summary = TryonSummary(items: [
            TryOn(id: "t1", owner: "person.alex", at: "2026-11-10T10:00:00+00:00", store: "Old Navy", name: "Wow Jeans", outcome: "returning"),
            TryOn(id: "t2", owner: "person.alex", at: "2026-11-25T10:00:00+00:00", name: "Blazer", outcome: "returning"),
            TryOn(id: "t3", owner: "person.alex", at: "2026-10-01T10:00:00+00:00", name: "Coat", outcome: "refunded"),
        ])
        let plan = NotificationPlanner.plan(input([], settings: OwnerSettings(), tryons: ["person.alex": summary]))
        #expect(plan.map(\.id) == ["tryon|t1"])
        #expect(plan.first?.body == "Still returning Wow Jeans to Old Navy? It's been 14 days.")
    }

    @Test func modesAndCapabilities() {
        var g = garment("g1", "Red sweater")
        g.v3.fitQuestion = FitQuestion(stage: "tightness", text: "How's the fit on the Red sweater lately?")
        let withTarget = OwnerSettings(fitEnabled: true, hasNotifyTarget: true)
        #expect(NotificationPlanner.plan(input([g], settings: withTarget)).isEmpty, "Home Assistant already notifies them")
        #expect(NotificationPlanner.plan(input([g], settings: withTarget, mode: .on)).count == 1)
        #expect(NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: true), mode: .off)).isEmpty)
        let old = Permissions(role: .admin, owner: nil, capabilities: ["wear_log"], wardrobeEnabled: true)
        #expect(NotificationPlanner.plan(input([g], settings: OwnerSettings(fitEnabled: true), permissions: old)).isEmpty)
    }
}
