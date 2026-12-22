@testable import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// 1.16: Settings → Days & suggestions (`owner/settings {schedule}`).
@Suite("Days & suggestions", .serialized)
@MainActor
struct DayScheduleTests {
    static let alex = "person.alex"

    /// docs/app-api.md's example.
    static let json = """
    {"source": "schedule", "calendar": null,
     "week": {"mon": "work", "tue": "work", "wed": "work", "thu": "work", "fri": "work", "sat": "off", "sun": "off"},
     "rotation": {"anchor": "2026-11-30", "pattern": ["uniform", "off", "off"]},
     "shift_start": "07:00", "shift_hours": 12, "evening": "21:00", "uniform": true,
     "deliver": "before_shift", "morning": "07:00", "overrides": {"2026-12-24": "away"}}
    """

    @Test func decodesEveryFieldAndSurvivesTheCache() throws {
        let s = try JSONDecoder.laundry.decode(DaySchedule.self, from: Data(Self.json.utf8))
        #expect(s.rotation == .init(anchor: "2026-11-30", pattern: ["uniform", "off", "off"]))
        #expect(s.uniform && s.calendar == nil && s.overrides == ["2026-12-24": "away"])
        #expect(s.summary() == "Rotation · shift 07:00 for 12 h")
        #expect(try JSONValue.from(s).decode(DaySchedule.self) == s)
        #expect(s.changes(from: s).isEmpty)
        let old = try JSONDecoder.laundry.decode(DaySchedule.self, from: Data(#"{"deliver": "off"}"#.utf8))
        #expect(old.rotation == nil && !old.uniform && old.overrides.isEmpty)
        #expect(old.planned("mon") == "work" && old.planned("sun") == "off")
    }

    @Test func sendsOnlyWhatChanged() throws {
        let old = try JSONDecoder.laundry.decode(DaySchedule.self, from: Data(Self.json.utf8))
        var new = old
        new.week["wed"] = "off"
        new.rotation = nil
        new.shiftHours = 8.5
        new.overrides = ["2026-12-26": "work"]
        #expect(new.changes(from: old) == [
            "week": ["wed": "off"], "rotation": .null, "shift_hours": 8.5,
            "overrides": ["2026-12-24": .null, "2026-12-26": "work"],
        ])
        new = old
        new.source = "calendar"
        new.calendar = "calendar.work"
        new.rotation?.pattern.append("work")
        #expect(new.changes(from: old) == [
            "source": "calendar", "calendar": "calendar.work",
            "rotation": ["anchor": "2026-11-30", "pattern": ["uniform", "off", "off", "work"]],
        ])
        new.calendar = nil
        var withCalendar = old
        withCalendar.calendar = "calendar.work"
        #expect(old.changes(from: withCalendar) == ["calendar": .null])
    }

    @Test func plainDatesStayTheSameDay() throws {
        for id in ["America/Chicago", "Pacific/Auckland", "UTC"] {
            let zone = try #require(TimeZone(identifier: id))
            let day = try #require(DaySchedule.day("2026-12-24", timeZone: zone))
            #expect(DaySchedule.dayString(day, timeZone: zone) == "2026-12-24")
            #expect(DaySchedule.dayString(day.addingTimeInterval(23 * 3600), timeZone: zone) == "2026-12-24")
        }
    }

    @Test func calendarsComeFromTheEntityList() async throws {
        let list: JSONValue = ["entities": [["ei": "light.a", "en": "A"], ["ei": "calendar.z_shift"], ["ei": "calendar.b", "en": "Birthdays"]]]
        #expect(CalendarChoice.fromRegistry(list) == [.init(id: "calendar.b", name: "Birthdays"), .init(id: "calendar.z_shift", name: "Z shift")])
        #expect(CalendarChoice.fromRegistry(.null).isEmpty)
        let h = try await Harness(server: await V0328Tests.server())
        try await h.start()
        #expect(try await h.client.calendars().map(\.id) == ["calendar.family", "calendar.work_shifts"])
        await h.stop()
    }

    @Test func savesAndKeepsAnEditMadeOnThePanel() async throws {
        let h = try await Harness(server: await V0328Tests.server())
        try await h.start()
        let opened = try #require(try await h.engine.call(.ownerSettings(owner: Self.alex)).decode(OwnerSettings.self).schedule)
        // Meanwhile, in the panel: another field.
        let panel = FakeHAServer.User(token: "panel", role: .admin)
        _ = try await h.server.handle(.ownerSettings(owner: Self.alex, ["schedule": ["evening": "22:30", "week": ["fri": "off"]]]), user: panel)

        var draft = opened
        draft.rotation = .init(anchor: "2026-12-22", pattern: ["uniform", "off", "off"])
        draft.week["mon"] = "away"
        draft.overrides["2026-12-25"] = "off"
        _ = try await h.engine.call(.ownerSettings(owner: Self.alex, ["schedule": .object(draft.changes(from: opened))]))
        let stored = try #require(h.store.ownerSettings(Self.alex).schedule)
        #expect(stored.rotation == draft.rotation && stored.overrides == ["2026-12-25": "off"])
        #expect(stored.planned("mon") == "away" && stored.planned("fri") == "off" && stored.evening == "22:30")

        _ = try await h.engine.call(.ownerSettings(owner: Self.alex, ["schedule": ["overrides": ["2026-12-25": .null], "rotation": .null]]))
        #expect(h.store.ownerSettings(Self.alex).schedule?.overrides.isEmpty == true)
        #expect(h.store.ownerSettings(Self.alex).schedule?.rotation == nil)
        await h.stop()
    }

    @Test func badValuesAreRefused() async throws {
        let h = try await Harness(server: await V0328Tests.server())
        try await h.start()
        let bad: [JSONValue] = [["shift_hours": 49], ["shift_start": "7:00"], ["calendar": "sensor.x"], ["week": ["mon": "holiday"]],
                                ["rotation": ["anchor": "2026-12-22", "pattern": []]]]
        for schedule in bad {
            await #expect(throws: HAError.self) { _ = try await h.engine.call(.ownerSettings(owner: Self.alex, ["schedule": schedule])) }
        }
        await h.stop()
    }
}
