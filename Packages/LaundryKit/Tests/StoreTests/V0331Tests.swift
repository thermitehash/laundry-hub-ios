@testable import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.31 (app 1.20): what someone has on isn't on the Standby pile (`flow_wearing`).
@Suite("Server 0.3.31: worn isn't on the pile", .serialized)
@MainActor
struct V0331Tests {
    static let alex = "person.alex"

    static func out(_ flow: String?, pile: Bool) -> Garment {
        var g = Garment(id: "x", uids: [], name: "Tee", owner: alex, washBin: "darks", dryType: "hang", state: "wearing",
                        location: nil, created: HADate.string(.now))
        g.v3.flow = flow
        g.v3.out = OutInfo(since: HADate.string(.now), pile: pile)
        return g
    }

    @Test func capabilityNamesItsRelease() {
        #expect(Capability.minimumVersion(Capability.flowWearing) == "0.3.31")
        #expect(DemoData.capabilities.contains(Capability.flowWearing))
        #expect(!DemoData.capabilities0329.contains(Capability.flowWearing))
    }

    @Test func wornIsCountedApart() throws {
        let worn = Self.out("wearing", pile: false), piled = Self.out("standby", pile: true)
        #expect(worn.isBeingWorn && worn.flowStep == nil && !piled.isBeingWorn)
        #expect(FlowCounts(garments: [worn, piled]) == FlowCounts(standby: 1, wearing: 1), "not untracked either")
        let meta = try JSONValue.parse(Data(#"{"flow":{"standby":1,"wearing":2}}"#.utf8)).decode(SnapshotMeta.self)
        #expect(meta.flow == FlowCounts(standby: 1, wearing: 2))
        #expect(worn.predictedFlow == "wearing" && piled.predictedFlow == "standby")
    }

    @Test func pickingFromThePileTakesItOffThePile() async throws {
        let h = try await Harness(server: await V0328Tests.server())
        try await h.start()
        h.engine.perform(.standby("w1"), label: "standby")
        try await h.until("on the pile") { h.store.garment("w1")?.v3.flow == "standby" && h.store.outboxCount == 0 }

        _ = try await h.engine.call(.setWearing(owner: Self.alex, ["w1", "w2"]))
        await h.engine.syncChanges()
        try await h.until("both worn") { ["w1", "w2"].allSatisfy { h.store.garment($0)?.isBeingWorn == true } }
        #expect(h.store.garment("w1")?.outLabel == "Wearing", "it said Out when it came from the pile")
        #expect(h.store.query.filtered(.flow(.standby, owner: Self.alex)).isEmpty)

        // The Standby pile button takes it off, at once.
        #expect(h.store.permissions.canStandby(try #require(h.store.garment("w1"))))
        h.engine.perform(.standby("w1"), label: "standby")
        #expect(h.store.garment("w1")?.flowStep == .standby)
        await h.stop()
    }

    @Test func anOlderServerCountsAsBefore() async throws {
        let h = try await Harness(server: await V0328Tests.server(DemoData.capabilities0329))
        try await h.start()
        _ = try await h.engine.call(.setWearing(owner: Self.alex, ["w1"]))
        await h.engine.syncChanges()
        try await h.until("out") { h.store.garment("w1")?.flowStep == .standby }
        #expect(h.store.garment("w1")?.isBeingWorn == false)
        await h.stop()
    }

    @Test func thePileReminderSkipsWhatsWorn() {
        var worn = Self.out("wearing", pile: false)
        worn.id = "worn"
        let input = NotificationPlanner.Input(
            garments: [worn, Self.out("standby", pile: true)], owners: [Self.alex], settings: [:], suggestions: [:], tryons: [:],
            permissions: NotificationPlannerTests.all, mode: .automatic)
        let plan = NotificationPlanner.pile(input.garments, reminder: PileReminder(enabled: true, time: "20:00"), input: input)
        #expect(plan.map(\.id) == ["pile|x"])
    }
}
