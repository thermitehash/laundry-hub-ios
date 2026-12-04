import FakeHA
import Foundation
import LaundryAPI
import Testing
@testable import HAClient

/// 1.9 (12): Heather signed in with only a Remote (Nabu Casa) address and a
/// long-lived token, and had no way to add Home afterwards. Settings now edits
/// each address and replaces the token, after checking the new value reaches
/// the same Home Assistant. Home and Remote can never be two servers.
@Suite("Address edit, token replace and server identity (1.9)")
struct AddressEditTests {
    static let homeA = URL(string: "http://192.168.1.38:8123")!
    static let remoteA = URL(string: "https://nz78abcdefgh.ui.nabu.casa")!
    /// Another Home Assistant on the network (a cabin, a test box, a typo'd IP).
    static let homeB = URL(string: "http://192.168.1.99:8123")!
    static let token = "long-lived-token-0000wxyz"
    static let identityA = ServerIdentity(locationName: "Woodbine", version: "2026.11.3", userID: "user-a")

    /// Two fake Home Assistants: A (Woodbine) at homeA and remoteA, B (Cabin) at homeB.
    /// The same token works on both, so only the identity check tells them apart.
    struct Servers {
        let a: FakeHAServer
        let b: FakeHAServer
        var factory: TransportFactory {
            let (a, b) = (a, b)
            return { url in FakeWebSocket(server: url.host() == AddressEditTests.homeB.host() ? b : a, latency: .milliseconds(2)) }
        }

        static func make() async -> Servers {
            let a = FakeHAServer()
            await a.addUser(.init(token: AddressEditTests.token, role: .admin, id: "user-a", name: "Heather"))
            await a.setHAConfig(["location_name": "Woodbine", "version": "2026.11.3", "internal_url": .null, "external_url": .null])
            let b = FakeHAServer()
            await b.addUser(.init(token: AddressEditTests.token, role: .admin, id: "user-b", name: "Heather"))
            await b.setHAConfig(["location_name": "Cabin", "version": "2026.10.1", "internal_url": .null, "external_url": .null])
            return Servers(a: a, b: b)
        }
    }

    final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var accounts: [Account] = []
        var last: Account? { lock.withLock { accounts.last } }
        var count: Int { lock.withLock { accounts.count } }
        func add(_ account: Account) { lock.withLock { accounts.append(account) } }
    }

    final class Statuses: @unchecked Sendable {
        private let lock = NSLock()
        private var _last = AddressStatus()
        var last: AddressStatus { lock.withLock { _last } }
        func set(_ status: AddressStatus) { lock.withLock { _last = status } }
    }

    static func client(_ servers: Servers, server: ServerConfig, token: String = token,
                       reachable: @escaping @Sendable (URL) -> Bool = { _ in true }) -> (LaundryClient, TokenProvider, Saved) {
        let saved = Saved()
        let tokens = TokenProvider(account: Account(server: server, credentials: .longLived(token)), persist: { saved.add($0) })
        let client = LaundryClient(tokens: tokens, transportFactory: servers.factory, http: FakeHTTP(server: servers.a),
                                   selector: EndpointSelector(probe: { url, _ in reachable(url) }))
        return (client, tokens, saved)
    }

    static func waitConnected(_ client: LaundryClient, to url: URL? = nil) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            if case .connected(let base) = await client.state, url.map({ ServerRoute.sameEndpoint($0, base) }) ?? true { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("never connected\(url.map { " to \(ServerRoute.redacted($0))" } ?? "")")
    }

    // MARK: Storage: 1.8 accounts and edits that touch one field only

    /// The exact shape 1.8 writes for Heather's account: long-lived token, Remote only. Never edit.
    static let v18RemoteOnly = #"{"credentials":{"longLived":{"_0":"LLT-18-remote-only-abcd"}},"server":{"externalURL":"https:\/\/nz78abcdefgh.ui.nabu.casa","name":"Home"}}"#
    /// 1.8 after a Remove of a found Home address.
    static let v18Removed = #"{"credentials":{"longLived":{"_0":"LLT-18-remote-only-abcd"}},"server":{"externalURL":"https:\/\/nz78abcdefgh.ui.nabu.casa","found":{"home":false,"instanceID":"0b9a7c1e","remote":false,"removedHome":true,"removedRemote":false}}}"#

    @Test func accountsFrom18DecodeUnchanged() throws {
        let account = try JSONDecoder().decode(Account.self, from: Data(Self.v18RemoteOnly.utf8))
        #expect(account.credentials == .longLived("LLT-18-remote-only-abcd"))
        #expect(account.server.internalURL == nil)
        #expect(account.server.externalURL == Self.remoteA)
        #expect(account.server.pinned == nil && account.server.cacheServer == nil)
        // The cache key stays the 1.8 one, so updating to 1.9 keeps the cache and outbox.
        #expect(account.server.cacheKeyServer == "https://nz78abcdefgh.ui.nabu.casa")
        let removed = try JSONDecoder().decode(Account.self, from: Data(Self.v18Removed.utf8))
        #expect(removed.server.found?.removedHome == true && removed.server.found?.instanceID == "0b9a7c1e")
        // Round trip: nothing new is written until something new is known.
        let again = try JSONEncoder().encode(account)
        #expect(!String(decoding: again, as: UTF8.self).contains("pinned"))
        #expect(try JSONDecoder().decode(Account.self, from: again) == account)
    }

    @Test func editingOneSlotLeavesEverythingElse() throws {
        var server = try JSONDecoder().decode(Account.self, from: Data(Self.v18RemoteOnly.utf8)).server
        server.pinned = Self.identityA
        let withHome = server.setting(.home, to: Self.homeA)
        #expect(withHome.internalURL == Self.homeA)
        #expect(withHome.externalURL == server.externalURL && withHome.name == server.name && withHome.pinned == server.pinned)
        #expect(!withHome.homeWasFound, "typed, not found")
        #expect(withHome.cacheKeyServer == server.cacheKeyServer, "the cache key never follows an edit")
        let newRemote = URL(string: "https://ha.example.com")!
        let edited = withHome.setting(.remote, to: newRemote)
        #expect(edited.internalURL == Self.homeA && edited.externalURL == newRemote)
        #expect(edited.cacheKeyServer == server.cacheKeyServer)
        // Editing a found Home address makes it typed.
        let found = ServerConfig(internalURL: Self.homeA, externalURL: Self.remoteA,
                                 found: FoundAddresses(instanceID: "u", home: true, remote: true))
        let typedHome = found.setting(.home, to: URL(string: "http://192.168.1.40:8123")!)
        #expect(!typedHome.homeWasFound && typedHome.remoteWasFound)
        // Clearing remembers not to add it back by itself.
        let cleared = withHome.setting(.home, to: nil)
        #expect(cleared.internalURL == nil && cleared.found?.removedHome == true && !AddressFinder.needsLookup(cleared))
        #expect(cleared.externalURL == Self.remoteA)
    }

    @Test func clientEditKeepsTokenAndRemote() async throws {
        let servers = await Servers.make()
        let (client, tokens, saved) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        await client.start()
        try await Self.waitConnected(client, to: Self.remoteA)
        try await client.checkAddress(Self.homeA, for: .home)
        try await client.setAddress(.home, to: Self.homeA)
        try await Self.waitConnected(client, to: Self.homeA)
        let account = await tokens.current
        #expect(account.credentials == .longLived(Self.token))
        #expect(account.server.externalURL == Self.remoteA)
        #expect(account.server.internalURL == Self.homeA)
        #expect(saved.last == account)
        await #expect(throws: AddressCheckError.bothEmpty) {
            try await client.setAddress(.remote, to: nil)
            try await client.setAddress(.home, to: nil)
        }
        #expect(await tokens.current.server.internalURL == Self.homeA, "the last address can't be cleared")
        #expect(await tokens.current.credentials == .longLived(Self.token))
        await client.stop()
    }

    // MARK: Pinning

    @Test func firstConnectPinsAndFreezesTheCacheKey() async throws {
        let servers = await Servers.make()
        let (client, tokens, saved) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        await client.start()
        try await Self.waitConnected(client)
        let pinned = await tokens.current.server.pinned
        #expect(pinned?.locationName == "Woodbine" && pinned?.version == "2026.11.3" && pinned?.userID == "user-a")
        #expect(await tokens.current.server.cacheServer == "https://nz78abcdefgh.ui.nabu.casa")
        #expect(saved.last?.server.pinned == pinned)
        await client.stop()
    }

    @Test func signInCheckPinsInMemoryOnly() async throws {
        let servers = await Servers.make()
        let (client, tokens, saved) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        try await client.connectOnce()
        #expect(await tokens.current.server.pinned != nil)
        #expect(saved.count == 0)
        await client.stop()
    }

    @Test func haUpdateMovesThePin() async throws {
        let servers = await Servers.make()
        var server = ServerConfig(internalURL: nil, externalURL: Self.remoteA)
        server.pinned = ServerIdentity(locationName: "Woodbine", version: "2026.10.0", userID: "user-a")
        let (client, tokens, _) = Self.client(servers, server: server)
        await client.start()
        try await Self.waitConnected(client)
        #expect(await tokens.current.server.pinned?.version == "2026.11.3")
        await client.stop()
    }

    @Test func identityRules() {
        let a = Self.identityA
        #expect(a.compare(to: a) == .same)
        var updated = a
        updated.version = "2026.12.0"
        #expect(updated.compare(to: a) == .upgraded)
        #expect(updated.compare(to: a, strict: true).isDifferent)
        var otherUser = updated
        otherUser.userID = "user-b"
        #expect(otherUser.compare(to: a).isDifferent, "a new version on another instance is not an update")
        var renamed = a
        renamed.locationName = "Cabin"
        #expect(renamed.compare(to: a).isDifferent)
        var otherInstance = a
        otherInstance.instanceID = "x"
        var pinnedInstance = a
        pinnedInstance.instanceID = "y"
        #expect(otherInstance.compare(to: pinnedInstance).isDifferent)
        var sameServerOtherUser = a
        sameServerOtherUser.userID = "user-c"
        #expect(sameServerOtherUser.compare(to: a, strict: true, ignoringUser: true) == .same)
    }

    // MARK: Two different Home Assistants

    @Test func editRefusesAnotherHomeAssistant() async throws {
        let servers = await Servers.make()
        let (client, tokens, saved) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        await client.start()
        try await Self.waitConnected(client)
        let before = await tokens.current
        let writes = saved.count
        await #expect(throws: AddressCheckError.differentServer(name: "Cabin", version: "2026.10.1")) {
            try await client.checkAddress(Self.homeB, for: .home)
        }
        await #expect(throws: AddressCheckError.duplicate(.remote)) {
            try await client.checkAddress(Self.remoteA, for: .home)
        }
        #expect(await tokens.current == before)
        #expect(saved.count == writes, "a refused check saves nothing")
        #expect(await servers.b.commandLog.isEmpty, "the check read get_config only, never Laundry Hub data")
        await client.stop()
    }

    @Test func mismatchAtConnectFallsBackThenRecovers() async throws {
        let servers = await Servers.make()
        // Home points at B by mistake; A is pinned (the account's first server).
        var server = ServerConfig(internalURL: Self.homeB, externalURL: Self.remoteA)
        server.pinned = Self.identityA
        let (client, tokens, _) = Self.client(servers, server: server)
        let statuses = Statuses()
        await client.onStatusChange { statuses.set($0) }
        await client.start()
        try await Self.waitConnected(client, to: Self.remoteA)
        #expect(await client.addressStatus.mismatched == [.home])
        #expect(statuses.last.mismatched == [.home])
        #expect(await servers.b.commandLog.isEmpty)
        // A network change must not switch back to the bad Home address.
        await client.networkChanged()
        try await Self.waitConnected(client, to: Self.remoteA)
        // Fixed in Settings: Home is A's own address now.
        try await client.checkAddress(Self.homeA, for: .home)
        try await client.setAddress(.home, to: Self.homeA)
        try await Self.waitConnected(client, to: Self.homeA)
        #expect(await client.addressStatus.mismatched.isEmpty)
        #expect(statuses.last.mismatched.isEmpty)
        #expect(await tokens.current.server.pinned?.locationName == "Woodbine")
        await client.stop()
    }

    @Test func onlyTheWrongServerReachableMeansNoConnection() async throws {
        let servers = await Servers.make()
        // The only saved address now answers as another Home Assistant.
        var server = ServerConfig(internalURL: Self.homeB, externalURL: nil)
        server.pinned = Self.identityA
        let (client, _, _) = Self.client(servers, server: server)
        await #expect(throws: HAError.noServerReachable) { try await client.connectOnce() }
        #expect(await client.addressStatus.mismatched == [.home])
        #expect(await servers.b.commandLog.isEmpty)
        await client.stop()
    }

    @Test func anAddressThatRejectsTheTokenIsSkipped() async throws {
        let servers = await Servers.make()
        let c = FakeHAServer()  // knows nothing of this token
        let factory: TransportFactory = { url in
            FakeWebSocket(server: url.host() == AddressEditTests.homeB.host() ? c : servers.a, latency: .milliseconds(2))
        }
        let saved = Saved()
        let tokens = TokenProvider(account: Account(server: ServerConfig(internalURL: Self.homeB, externalURL: Self.remoteA),
                                                    credentials: .longLived(Self.token)), persist: { saved.add($0) })
        let client = LaundryClient(tokens: tokens, transportFactory: factory, http: FakeHTTP(server: servers.a),
                                   selector: EndpointSelector(probe: { _, _ in true }))
        await client.start()
        try await Self.waitConnected(client, to: Self.remoteA)
        #expect(await client.addressStatus.mismatched == [.home])
        if case .signedOut = await client.state { Issue.record("must not sign out while Remote works") }
        await client.stop()
    }

    // MARK: Token replace

    @Test func replaceTokenValidatesFirst() async throws {
        let servers = await Servers.make()
        await servers.a.addUser(.init(token: "new-long-lived-token-9876", role: .admin, id: "user-a", name: "Heather"))
        let (client, tokens, _) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        await client.start()
        try await Self.waitConnected(client)
        await #expect(throws: AddressCheckError.rejected) { try await client.replaceToken("not-a-real-token") }
        #expect(await tokens.current.credentials == .longLived(Self.token), "the old token stays")
        await #expect(throws: AddressCheckError.emptyToken) { try await client.replaceToken("  ") }
        try await client.replaceToken(" new-long-lived-token-9876\n")
        #expect(await tokens.current.credentials == .longLived("new-long-lived-token-9876"))
        #expect(await tokens.current.server.externalURL == Self.remoteA, "the Remote address is untouched")
        try await Self.waitConnected(client)
        await client.stop()
    }

    @Test func replaceTokenRefusesAnotherServersToken() async throws {
        let servers = await Servers.make()
        await servers.b.addUser(.init(token: "cabin-token-000000", role: .admin, id: "user-b2"))
        // Connected to A via Home; B's token only works on B, so point a lone address at B's host to try it.
        let (client, tokens, _) = Self.client(servers, server: ServerConfig(internalURL: nil, externalURL: Self.remoteA))
        await client.start()
        try await Self.waitConnected(client)
        await #expect(throws: AddressCheckError.rejected) { try await client.replaceToken("cabin-token-000000") }
        #expect(await tokens.current.credentials == .longLived(Self.token))
        await client.stop()
    }

    @Test func oauthAccountsHaveNoTokenToReplace() async throws {
        let servers = await Servers.make()
        let tokens = TokenProvider(account: Account(server: ServerConfig(internalURL: nil, externalURL: Self.remoteA),
                                                    credentials: .oauth(TokenSet(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, clientID: "c"))),
                                   persist: { _ in })
        let client = LaundryClient(tokens: tokens, transportFactory: servers.factory, http: FakeHTTP(server: servers.a))
        await #expect(throws: AddressCheckError.notLongLived) { try await client.replaceToken("x") }
    }

    // MARK: Masking

    @Test func remoteAndTokenAreMasked() {
        #expect(ServerRoute.masked(Self.remoteA) == "nz78…ui.nabu.casa")
        #expect(ServerRoute.masked(URL(string: "https://home.example.com")!) == "ho…example.com")
        #expect(ServerRoute.masked(URL(string: "https://203.0.113.7:8123")!) == "203…")
        #expect(ServerRoute.masked(Self.homeA) == "192.168.1.38:8123", "a LAN address may be shown")
        #expect(ServerRoute.masked(URL(string: "http://homeassistant.local:8123")!) == "homeassistant.local:8123")
        #expect(ServerRoute.label(Self.remoteA, slot: .remote) == "nz78…ui.nabu.casa")
        #expect(ServerRoute.label(URL(string: "https://ha.example.com")!, slot: .home) == "ha.example.com")
        #expect(ServerRoute.redacted(Self.remoteA) == "https://nz78…ui.nabu.casa")
        #expect(ServerRoute.redacted(Self.homeA) == "http://192.168.1.38:8123")
        #expect(ServerRoute.maskToken(Self.token) == "••••••wxyz")
        #expect(ServerRoute.maskToken("short") == "••••••")
        #expect(!ServerRoute.maskToken(Self.token).contains("long-lived"))
    }

    // MARK: Address finder diagnostics and the suggestion

    static let config = HAConfigInfo(internalURL: nil, externalURL: URL(string: "https://ha.woodbine.example")!,
                                     locationName: "Woodbine", version: "2026.11.3")

    @Test func whyNothingNamesTheReason() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remoteA)
        #expect(AddressFinder.whyNothing(server: server, config: Self.config, nearby: []).contains("Local Network"))
        let noUUID = DiscoveredServer(name: "Woodbine", internalURL: Self.homeA, externalURL: nil, version: "2026.11.3")
        #expect(AddressFinder.whyNothing(server: server, config: Self.config, nearby: [noUUID]).contains("no uuid"))
        // Heather's case: the TXT external_url is her own domain, not the Nabu Casa address she signed in with.
        let ownDomain = DiscoveredServer(name: "Woodbine", internalURL: Self.homeA, externalURL: URL(string: "https://ha.woodbine.example")!,
                                         version: "2026.11.3", uuid: "u1")
        let reason = AddressFinder.whyNothing(server: server, config: Self.config, nearby: [ownDomain])
        #expect(reason.contains("remote address mismatch"))
        #expect(!reason.contains("nabu.casa") && !reason.contains("192.168"), "no addresses in the log")
        let oldVersion = DiscoveredServer(name: "Woodbine", internalURL: Self.homeA, externalURL: Self.remoteA, version: "2025.1.0", uuid: "u1")
        #expect(AddressFinder.whyNothing(server: server, config: Self.config, nearby: [oldVersion]).contains("version/location"))
    }

    @Test func suggestsHomeWhenNameAndVersionMatch() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remoteA)
        let ownDomain = DiscoveredServer(name: "Woodbine", internalURL: Self.homeA, externalURL: URL(string: "https://ha.woodbine.example")!,
                                         version: "2026.11.3", uuid: "u1")
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [ownDomain]) == nil)
        #expect(AddressFinder.suggestHome(server: server, config: Self.config, nearby: [ownDomain]) == Self.homeA)
        // Another name, another version, two candidates, a removed Home, or a Home already set: nothing.
        let cabin = DiscoveredServer(name: "Cabin", internalURL: Self.homeB, externalURL: nil, version: "2026.11.3", uuid: "u2")
        #expect(AddressFinder.suggestHome(server: server, config: Self.config, nearby: [cabin]) == nil)
        let twin = DiscoveredServer(name: "Woodbine", internalURL: Self.homeB, externalURL: nil, version: "2026.11.3", uuid: "u3")
        #expect(AddressFinder.suggestHome(server: server, config: Self.config, nearby: [ownDomain, twin]) == nil)
        #expect(AddressFinder.suggestHome(server: server.setting(.home, to: nil), config: Self.config, nearby: [ownDomain]) == nil)
        #expect(AddressFinder.suggestHome(server: server.setting(.home, to: Self.homeA), config: Self.config, nearby: [ownDomain]) == nil)
        var pinned = server
        pinned.pinned = ServerIdentity(locationName: "Woodbine", version: "2026.11.3", userID: "u", instanceID: "other")
        #expect(AddressFinder.suggestHome(server: pinned, config: Self.config, nearby: [ownDomain]) == nil)
    }

    @Test func clientOffersTheSuggestion() async throws {
        let servers = await Servers.make()
        let ownDomain = DiscoveredServer(name: "Woodbine", internalURL: Self.homeA, externalURL: URL(string: "https://ha.woodbine.example")!,
                                         version: "2026.11.3", uuid: "u1")
        let tokens = TokenProvider(account: Account(server: ServerConfig(internalURL: nil, externalURL: Self.remoteA),
                                                    credentials: .longLived(Self.token)), persist: { _ in })
        let client = LaundryClient(tokens: tokens, transportFactory: servers.factory, http: FakeHTTP(server: servers.a),
                                   selector: EndpointSelector(probe: { _, _ in true }), nearby: { [ownDomain] })
        await client.start()
        let deadline = ContinuousClock.now + .seconds(60)
        while await client.addressStatus.homeSuggestion == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await client.addressStatus.homeSuggestion == Self.homeA)
        #expect(await tokens.current.server.internalURL == nil, "a suggestion saves nothing")
        await client.dismissHomeSuggestion()
        #expect(await client.addressStatus.homeSuggestion == nil)
        await client.stop()
    }
}
