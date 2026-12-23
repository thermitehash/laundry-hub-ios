@testable import FakeHA
import Foundation
import HAClient
@testable import LaundryAPI
import Testing
@testable import Store

/// Laundry Hub v0.3.30 (app 1.19): weather in Home Assistant's units (`weather_units`).
@Suite("Server 0.3.30: weather units", .serialized)
@MainActor
struct V0330Tests {
    static func server(_ capabilities: [String], units: WeatherUnits?) async -> FakeHAServer {
        let server = await V0319Tests.server(capabilities)
        await server.setWeatherUnits(units)
        return server
    }

    @Test func capabilityNamesItsRelease() {
        #expect(Capability.minimumVersion(Capability.weatherUnits) == "0.3.30")
        #expect(DemoData.capabilities.contains(Capability.weatherUnits))
        #expect(!DemoData.capabilities0329.contains(Capability.weatherUnits))
    }

    @Test func decodesAndKeepsTheUnits() throws {
        let json = #"{"units": {"temperature": "°F", "wind_speed": "mph", "new": 1}}"#
        let meta = try JSONDecoder().decode(SnapshotMeta.self, from: Data(json.utf8))
        #expect(meta.units == .us)
        let cached = try JSONDecoder().decode(SnapshotMeta.self, from: JSONEncoder().encode(meta))
        #expect(cached.units == .us, "the offline cache keeps them")
        #expect(try JSONDecoder().decode(SnapshotMeta.self, from: Data("{}".utf8)).units == nil)
        #expect(try JSONDecoder().decode(WeatherUnits.self, from: Data("{}".utf8)) == .metric)
    }

    @Test func showsTheServersUnits() async throws {
        let us = try await Harness(server: await Self.server(DemoData.capabilities, units: .us))
        try await us.start()
        #expect(us.store.weatherUnits == .us)
        let metric = try await Harness(server: await Self.server(DemoData.capabilities, units: .metric))
        try await metric.start()
        #expect(metric.store.weatherUnits == .metric)
    }

    @Test func olderServersStayInCelsius() async throws {
        let h = try await Harness(server: await Self.server(DemoData.capabilities0329, units: nil))
        try await h.start()
        #expect(h.store.weatherUnits == .metric)
    }

    /// The server is updated while the app has a cache without units: read `data` again.
    @Test func anUpdatedServerIsReadAgain() async throws {
        let h = try await Harness(server: await Self.server(DemoData.capabilities, units: .us))
        try await h.start()
        let info = try #require(h.store.apiInfo)
        #expect(!h.engine.needsFeedsReload(info))
        h.store.updateFeeds { $0.units = nil }
        #expect(h.engine.needsFeedsReload(info))
    }

    @Test func conversions() {
        #expect(WeatherUnits.us.temperature(0) == "32°F" && WeatherUnits.us.temperature(-40) == "-40°F")
        #expect(WeatherUnits.metric.temperature(8.6) == "9°C")
        #expect(WeatherUnits.us.wind(40.2) == "25 mph" && WeatherUnits.metric.wind(40.2) == "40 km/h")
    }
}
