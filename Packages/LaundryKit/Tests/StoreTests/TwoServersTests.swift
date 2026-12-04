import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// 1.9 (12): Home and Remote pointing at two different Home Assistants must
/// never mix their data in the cache, and the outbox must never send a write
/// to the wrong one.
@MainActor
@Suite("Two Home Assistants behind one account (1.9)")
struct TwoServersTests {
    static let homeA = URL(string: "http://192.168.1.38:8123")!
    static let remoteA = URL(string: "https://nz78abcdefgh.ui.nabu.casa")!
    static let homeB = URL(string: "http://192.168.1.99:8123")!

    struct Setup {
        let a: FakeHAServer
        let b: FakeHAServer
        let store: LaundryStore
        let engine: SyncEngine
        let tokens: TokenProvider
    }

    /// A (Woodbine) is the account's server; B (Cabin) has the same garments
    /// seeded, so a leaked write would show up there as a renamed g1.
    func setup(home: URL?, remote: URL?, pin: Bool = true, cacheServer: String? = nil) async throws -> Setup {
        let a = await Harness.smallServer()
        await a.setHAConfig(["location_name": "Woodbine", "version": "2026.11.3", "internal_url": .null, "external_url": .null])
        let b = await Harness.smallServer()
        await b.setHAConfig(["location_name": "Cabin", "version": "2026.10.1", "internal_url": .null, "external_url": .null])
        await b.addUser(.init(token: "admin-token", role: .admin, id: "user-cabin"))
        var server = ServerConfig(internalURL: home, externalURL: remote, cacheServer: cacheServer)
        if pin { server.pinned = ServerIdentity(locationName: "Woodbine", version: "2026.11.3", userID: "user-admin-token") }
        let tokens = TokenProvider(account: Account(server: server, credentials: .longLived("admin-token")), persist: { _ in })
        let other = Self.homeB.host()
        let factory: TransportFactory = { url in
            FakeWebSocket(server: url.host() == other ? b : a)
        }
        let client = LaundryClient(tokens: tokens, transportFactory: factory, http: FakeHTTP(server: a),
                                   selector: EndpointSelector(probe: { _, _ in true }))
        let store = LaundryStore(container: try CacheSchema.container(appGroup: nil, inMemory: true))
        return Setup(a: a, b: b, store: store, engine: SyncEngine(store: store, client: client), tokens: tokens)
    }

    func name(_ server: FakeHAServer) async -> String? {
        await server.garmentName("g1")
    }

    func until(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(60)
        while await !condition() {
            if Date() > deadline { throw TimeoutError(what: what) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func mismatchedHomeIsNeverSyncedFromOrWrittenTo() async throws {
        let s = try await setup(home: Self.homeB, remote: Self.remoteA)
        s.engine.start()
        try await until("synced through Remote") { s.engine.isConnected && s.store.hasData && !s.engine.isSyncing }
        guard case .connected(let base) = s.engine.connection else { Issue.record("not connected"); return }
        #expect(base == Self.remoteA)
        #expect(await s.engine.client.addressStatus.mismatched == [.home])
        s.engine.perform(.updateGarment("g1", ["name": "Renamed"]), label: "g1")
        try await until("write sent") { await name(s.a) == "Renamed" && s.store.outboxCount == 0 }
        #expect(await s.b.commandLog.isEmpty, "nothing read from or written to the other Home Assistant")
        #expect(await name(s.b) == "Navy cardigan")
        s.engine.stop()
    }

    @Test func onlyTheWrongServerMeansNoSyncAndNoOutboxSend() async throws {
        // The cache already belongs to this account (as after earlier syncs).
        let s = try await setup(home: Self.homeB, remote: nil, cacheServer: "https://nz78abcdefgh.ui.nabu.casa")
        _ = s.store.claim(accountKey: "https://nz78abcdefgh.ui.nabu.casa|user-admin-token", userName: "Admin")
        s.engine.start()
        try await until("mismatch seen") { await s.engine.client.addressStatus.mismatched == [.home] }
        s.engine.perform(.updateGarment("g1", ["name": "Renamed"]), label: "g1")
        try await Task.sleep(for: .milliseconds(500))
        #expect(!s.engine.isConnected)
        #expect(!s.store.hasData, "nothing from the other server reached the cache")
        #expect(s.store.garments.isEmpty)
        #expect(s.store.outboxCount == 1, "the write waits instead of going to the other server")
        #expect(await s.b.commandLog.isEmpty)
        #expect(await name(s.b) == "Navy cardigan")

        // Recovery: Home edited to A's real address. The queued write goes to A.
        try await s.engine.client.checkAddress(Self.homeA, for: .home)
        try await s.engine.client.setAddress(.home, to: Self.homeA)
        try await until("write sent to A") { await name(s.a) == "Renamed" && s.store.outboxCount == 0 }
        #expect(await s.engine.client.addressStatus.mismatched.isEmpty)
        #expect(await s.b.commandLog.isEmpty)
        s.engine.stop()
    }

    @Test func addingHomeKeepsTheCacheAndOutbox() async throws {
        // Heather's 1.8 account: Remote only, no pin yet. The cache key is the Remote address.
        let s = try await setup(home: nil, remote: Self.remoteA, pin: false)
        s.engine.start()
        try await until("synced") { s.engine.isConnected && s.store.hasData && !s.engine.isSyncing }
        let key = s.store.accountKey
        #expect(key?.hasPrefix("https://nz78abcdefgh.ui.nabu.casa|") == true)
        s.engine.stop()
        try await until("offline") { !s.engine.isConnected }
        // Offline: a queued write, then Home is added in Settings (checked against the pin).
        s.engine.perform(.updateGarment("g1", ["name": "Queued"]), label: "g1")
        #expect(s.store.outboxCount == 1)
        try await s.engine.client.checkAddress(Self.homeA, for: .home)
        try await s.engine.client.setAddress(.home, to: Self.homeA)
        #expect(s.store.outboxCount == 1)
        s.engine.start()
        try await until("synced through Home") {
            if case .connected(let base) = s.engine.connection { return base == Self.homeA && s.store.outboxCount == 0 && !s.engine.isSyncing }
            return false
        }
        #expect(s.store.accountKey == key, "same cache: no wipe, no lost outbox")
        #expect(await name(s.a) == "Queued")
        s.engine.stop()
    }
}
