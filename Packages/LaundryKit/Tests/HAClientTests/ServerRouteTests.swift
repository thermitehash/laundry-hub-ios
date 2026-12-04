import FakeHA
import Foundation
import LaundryAPI
import Testing
@testable import HAClient

/// Heather's 1.1 (2) report: on LTE, Settings → Home Assistant said "Using: Nabu
/// Casa" while Sync → Server still showed the home IP. Every Server row now comes
/// from one `ServerRoute`, and a network change re-picks the address live.
@Suite("Server route: home vs remote")
struct ServerRouteTests {
    static let home = URL(string: "http://192.168.1.38:8123")!
    static let remote = URL(string: "https://abcd1234.ui.nabu.casa")!
    static let server = ServerConfig(internalURL: home, externalURL: remote)

    /// A simulated network: whether the home address answers.
    final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private var _atHome: Bool
        init(atHome: Bool) { _atHome = atHome }
        var atHome: Bool {
            get { lock.withLock { _atHome } }
            set { lock.withLock { _atHome = newValue } }
        }
    }

    @Test func displayAndUsing() {
        let atHome = ServerRoute(server: Self.server, connected: Self.home)
        #expect(ServerRoute.display(atHome.home) == "192.168.1.38:8123")
        #expect(ServerRoute.display(atHome.remote) == "abcd1234.ui.nabu.casa")
        #expect(atHome.using == .home)
        #expect(ServerRoute(server: Self.server, connected: Self.remote).using == .remote)
        #expect(ServerRoute(server: Self.server, connected: nil).using == nil)
        // Same endpoint even with an explicit default port or a trailing slash.
        #expect(ServerRoute(server: Self.server, connected: URL(string: "https://ABCD1234.ui.nabu.casa:443/")!).using == .remote)
    }

    @Test func redactedNeverCarriesCredentialsOrQuery() {
        let url = URL(string: "https://user:secret@abcd1234.ui.nabu.casa/api/websocket?access_token=TOKEN")!
        let text = ServerRoute.redacted(url)
        #expect(text == "https://abcd…ui.nabu.casa")  // 1.9: masked
        #expect(!text.contains("secret") && !text.contains("TOKEN") && !text.contains("user"))
        #expect(ServerRoute.display(url) == "abcd1234.ui.nabu.casa")
    }

    private func client(_ network: Network, fake: FakeHAServer) -> LaundryClient {
        let selector = EndpointSelector(probe: { base, _ in
            // The remote address always answers; home only on home Wi-Fi.
            ServerRoute.sameEndpoint(base, ServerRouteTests.home) ? network.atHome : true
        })
        let tokens = TokenProvider(account: Account(server: Self.server, credentials: .longLived("admin-token")), persist: { _ in })
        return LaundryClient(tokens: tokens, transportFactory: FakeWebSocket.factory(fake, latency: .milliseconds(15)), http: FakeHTTP(server: fake),
                             selector: selector)
    }

    /// Waits for the client's own state changes, not a short wall-clock deadline: a
    /// starved CI simulator once stalled the whole process ~29 s mid-test (the old
    /// 10 s polling deadline failed while the client did connect). 90 s is only a
    /// failsafe for a client that never connects.
    private func waitForRoute(_ client: LaundryClient, _ using: ServerRoute.Using) async throws {
        let states = await client.states()
        let found = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await state in states {
                    if case .connected(let base) = state,
                       ServerRoute(server: ServerRouteTests.server, connected: base).using == using { return true }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(90))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !found { Issue.record("never connected via \(using.rawValue); state \(await client.state)") }
    }

    @Test func homeWiFiUsesHome() async throws {
        let client = client(Network(atHome: true), fake: FakeHAServer())
        await client.start()
        try await waitForRoute(client, .home)
        await client.stop()
    }

    @Test func cellularUsesRemote() async throws {
        let client = client(Network(atHome: false), fake: FakeHAServer())
        await client.start()
        try await waitForRoute(client, .remote)
        await client.stop()
    }

    @Test func networkChangeSwitchesLiveBothWays() async throws {
        let network = Network(atHome: true)
        let client = client(network, fake: FakeHAServer())
        await client.start()
        try await waitForRoute(client, .home)

        network.atHome = false  // left the house: Wi-Fi off, LTE on
        await client.networkChanged()
        try await waitForRoute(client, .remote)

        network.atHome = true  // back home: the remote socket would keep working, but home is preferred
        await client.networkChanged()
        try await waitForRoute(client, .home)

        // Leaving and coming back quickly, many times: the old socket closing late
        // must never knock the new one offline (the CI flake: a cancelled run loop
        // cleared the new connection when its old socket finished closing).
        for round in 0..<12 {
            let away = round % 2 == 0
            network.atHome = !away
            await client.networkChanged()
            try await waitForRoute(client, away ? .remote : .home)
        }

        // No change → no reconnect.
        await client.networkChanged()
        if case .connected(let base) = await client.state { #expect(base == Self.home) }
        await client.stop()
    }
}
