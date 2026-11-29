import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Sign-in to live sync, end to end against the fake Home Assistant.
@MainActor
@Suite("Integration", .serialized)
struct SignInTests {
    let base = URL(string: "http://ha.local:8123")!

    func engine(_ server: FakeHAServer, credentials: Credentials) throws -> SyncEngine {
        let account = Account(server: ServerConfig(internalURL: base, externalURL: nil), credentials: credentials)
        let client = LaundryClient(tokens: TokenProvider(account: account, session: FakeHAURLProtocol.session(for: server), persist: { _ in }),
                                   transportFactory: FakeWebSocket.factory(server), http: FakeHTTP(server: server))
        return SyncEngine(store: LaundryStore(container: try CacheSchema.container(appGroup: nil, inMemory: true)), client: client)
    }

    func wait(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        // Running time only (CI stalls the process for seconds at a time), with a wall-clock failsafe.
        var waited: Double = 0
        let failsafe = Date().addingTimeInterval(120)
        var last = Date()
        while !condition() {
            guard waited < 5, Date() < failsafe else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
            let now = Date()
            waited += min(now.timeIntervalSince(last), 0.05)
            last = now
        }
    }

    @Test func oauthSignInThroughLiveSync() async throws {
        let server = await DemoData.server()
        await server.registerCode("code-xyz", token: "admin-token")
        let callback = URL(string: "laundryhub://auth?code=code-xyz&state=st")!
        let code = try HAAuth.code(from: callback, expectedState: "st")
        let tokens = try await HAAuth.exchange(code: code, base: base, session: FakeHAURLProtocol.session(for: server))
        let engine = try engine(server, credentials: .oauth(tokens))

        let info = try await engine.checkServer()
        #expect(info.role == .admin)
        #expect(info.integrationVersion == "0.3.13")

        engine.start()
        try await wait("synced") { engine.store.hasData && engine.isListening && !engine.isSyncing }
        #expect(engine.store.garments.count == DemoData.garmentCount)
        #expect(engine.store.waitingCards.count == 3)
        #expect(engine.store.archivedCards.count == 1)
        #expect(engine.store.meta.stationHealth.count == 3)

        // A station tap on the server shows up live (event + changes).
        await server.stationTap(uid: DemoData.uid(0), station: Station.laundry)
        try await wait("tap") { engine.store.garment("g1")?.state == "in_wash" }
        #expect(engine.store.liveTaps.first?.garmentID == "g1")

        // A write goes out with if_rev and comes back as the server's record.
        engine.perform(.wardrobe("g1", ["wear_for": "work"]), label: "your edit")
        try await wait("write") { engine.store.outboxCount == 0 }
        #expect(engine.store.garment("g1")?.rev == (await server.garments["g1"]?.rev))
        engine.stop()
    }

    @Test func unsupportedAPIVersionIsRefused() async throws {
        let server = FakeHAServer()
        await server.setAPIVersion(2)
        let engine = try engine(server, credentials: .longLived("admin-token"))
        await #expect(throws: ServerCheckError.incompatible(.appTooOld(serverAPIVersion: 2, serverVersion: "0.2.5", minClient: nil))) {
            try await engine.checkServer()
        }
    }

    @Test func missingIntegrationIsRefused() async throws {
        let server = FakeHAServer()
        await server.setInstalled(false)
        let engine = try engine(server, credentials: .longLived("admin-token"))
        await #expect(throws: ServerCheckError.notInstalled) { try await engine.checkServer() }
    }

    @Test func badTokenSignsOut() async throws {
        let engine = try engine(FakeHAServer(), credentials: .longLived("revoked"))
        await #expect(throws: HAError.self) { try await engine.checkServer() }
        #expect(await engine.client.state == .signedOut(HAError.authInvalid("Invalid access token or password").localizedDescription))
    }

    @Test func memberReadsAreFiltered() async throws {
        let server = await DemoData.server()
        let engine = try engine(server, credentials: .longLived("member-token"))
        let info = try await engine.checkServer()
        #expect(info.role == .member && info.owner == "person.riley")
        try await engine.fullRead()
        #expect(Set(engine.store.garments.compactMap(\.owner)) == ["person.riley"])
        #expect(engine.store.unknownTags.isEmpty)
        // With purchase_assign, only cards assigned to them (the demo assigns one to Riley).
        #expect(engine.store.waitingCards.map(\.id) == ["c3"])
        #expect(engine.store.waitingCards.allSatisfy { $0.owner == "person.riley" })
        #expect(!engine.store.permissions.canDelete)
        // Members can't move other people's garments by tap.
        #expect(engine.store.garment("g1") == nil)
        do {
            _ = try await engine.call(.tap(uid: DemoData.uid(0), deviceName: "Kid", action: "put_away:closet_1"))
            Issue.record("expected unauthorized")
        } catch let error as HAError {
            #expect(error.code == "unauthorized")
        }
    }

    @Test func photoURLIsResignedOnDemand() async throws {
        let server = await DemoData.server()
        let engine = try engine(server, credentials: .longLived("admin-token"))
        _ = try await engine.checkServer()
        let result = try await engine.call(.photoURL(garmentID: "g1", filename: "g1a.jpg", size: .thumb))
        #expect(result["url"]?.stringValue?.hasPrefix("/api/laundry_hub/photos/g1a.thumb.jpg") == true)
        #expect(result["expires_in"]?.intValue == 86400)
        let data = try await engine.client.download(try #require(result["url"]?.stringValue))
        #expect(data.count > 1000)
    }
}
