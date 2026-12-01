import FakeHA
import Foundation
import LaundryAPI
import Testing
@testable import HAClient

/// 1.8: Heather signed in again while away and ended up with only the Remote
/// address. The app now adds the missing one by itself, but only after a Bonjour
/// record with HA's instance uuid proves it is the same Home Assistant.
@Suite("Address finder (1.8)")
struct AddressFinderTests {
    static let home = URL(string: "http://192.168.1.38:8123")!
    static let remote = URL(string: "https://abcd1234.ui.nabu.casa")!
    static let uuid = "0b9a7c1e5d3f4a2b8c6d1e0f9a8b7c6d"
    static let config = HAConfigInfo(internalURL: home, externalURL: remote, locationName: "Woodbine", version: "2026.11.3")

    static func record(uuid: String? = AddressFinderTests.uuid, home: URL? = AddressFinderTests.home,
                       remote: URL? = AddressFinderTests.remote, name: String = "Woodbine",
                       version: String = "2026.11.3") -> DiscoveredServer {
        DiscoveredServer(name: name, internalURL: home, externalURL: remote, version: version, uuid: uuid)
    }

    // MARK: Adding

    @Test func remoteOnlyGetsHomeFromGetConfigConfirmedByBonjour() throws {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let updated = try #require(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record()]))
        #expect(updated.internalURL == Self.home)
        #expect(updated.externalURL == Self.remote)
        #expect(updated.homeWasFound && !updated.remoteWasFound)
        #expect(updated.found?.instanceID == Self.uuid)
    }

    @Test func homeOnlyGetsHttpsRemote() throws {
        let server = ServerConfig(internalURL: Self.home, externalURL: nil)
        let updated = try #require(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record()]))
        #expect(updated.externalURL == Self.remote)
        #expect(updated.remoteWasFound && !updated.homeWasFound)
    }

    @Test func bonjourIsTheFallbackWhenGetConfigHasNoAddress() throws {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let config = HAConfigInfo(internalURL: nil, externalURL: nil, locationName: "Woodbine", version: "2026.11.3")
        let updated = try #require(AddressFinder.propose(server: server, config: config, nearby: [Self.record()]))
        #expect(updated.internalURL == Self.home)
    }

    @Test func neverReplacesATypedAddress() {
        let server = ServerConfig(internalURL: URL(string: "http://homeassistant.local:8123")!, externalURL: Self.remote)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record()]) == nil)
        #expect(!AddressFinder.needsLookup(server))
    }

    // MARK: Refusing (the token must never go to another server)

    @Test func nothingWithoutBonjour() {
        // Away from home: get_config alone can't prove the address is this instance.
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: []) == nil)
    }

    @Test func recordWithoutUUIDIsIgnored() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record(uuid: nil)]) == nil)
    }

    @Test func anotherInstanceIsNotUs() {
        // A Home Assistant that doesn't announce our Remote address isn't ours,
        // even with the same name and version.
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let other = Self.record(uuid: "ffff", remote: URL(string: "https://other.ui.nabu.casa")!)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [other]) == nil)
    }

    @Test func versionOrNameMismatchRefuses() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record(version: "2025.1.0")]) == nil)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record(name: "Cabin")]) == nil)
    }

    @Test func twoInstancesClaimingUsRefuses() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let spoof = Self.record(uuid: "ffff", home: URL(string: "http://192.168.1.99:8123")!)
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record(), spoof]) == nil)
    }

    @Test func getConfigAndBonjourMustAgree() {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let config = HAConfigInfo(internalURL: URL(string: "http://10.0.0.5:8123")!, externalURL: Self.remote,
                                  locationName: "Woodbine", version: "2026.11.3")
        #expect(AddressFinder.propose(server: server, config: config, nearby: [Self.record()]) == nil)
    }

    @Test func plainHttpRemoteIsNeverAdded() {
        let server = ServerConfig(internalURL: Self.home, externalURL: nil)
        let http = URL(string: "http://my-ha.example.com:8123")!
        let config = HAConfigInfo(internalURL: Self.home, externalURL: http, locationName: "Woodbine", version: "2026.11.3")
        #expect(AddressFinder.propose(server: server, config: config, nearby: [Self.record(remote: http)]) == nil)
    }

    @Test func pinnedInstanceMustMatch() {
        var server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        server.found = FoundAddresses(instanceID: "pinned-elsewhere")
        #expect(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record()]) == nil)
    }

    // MARK: Remove

    @Test func removedAddressIsNotAddedBack() throws {
        let server = ServerConfig(internalURL: nil, externalURL: Self.remote)
        let added = try #require(AddressFinder.propose(server: server, config: Self.config, nearby: [Self.record()]))
        let removed = AddressFinder.remove(.home, from: added)
        #expect(removed.internalURL == nil && removed.found?.removedHome == true && !removed.homeWasFound)
        #expect(!AddressFinder.needsLookup(removed))
        #expect(AddressFinder.propose(server: removed, config: Self.config, nearby: [Self.record()]) == nil)
    }

    @Test func removeLeavesTypedAddressesAlone() {
        let server = ServerConfig(internalURL: Self.home, externalURL: Self.remote)
        #expect(AddressFinder.remove(.home, from: server) == server)
        #expect(AddressFinder.remove(.remote, from: server) == server)
    }

    // MARK: Using a found Home address

    @Test func verifiesOnlyTheSameInstanceAtThatAddress() {
        #expect(AddressFinder.verifies(Self.home, instanceID: Self.uuid, nearby: [Self.record()]))
        #expect(!AddressFinder.verifies(Self.home, instanceID: Self.uuid, nearby: []))
        #expect(!AddressFinder.verifies(Self.home, instanceID: Self.uuid, nearby: [Self.record(uuid: "ffff")]))
        // Another instance announcing the same address too: don't trust it.
        #expect(!AddressFinder.verifies(Self.home, instanceID: Self.uuid, nearby: [Self.record(), Self.record(uuid: "ffff")]))
    }

    @Test func selectorSkipsAFoundHomeThatDoesNotVerify() async {
        let server = ServerConfig(internalURL: Self.home, externalURL: Self.remote,
                                  found: FoundAddresses(instanceID: Self.uuid, home: true))
        let always: EndpointSelector.Probe = { _, _ in true }
        #expect(await EndpointSelector(probe: always, verifier: { _, _ in false }).choose(server) == Self.remote)
        #expect(await EndpointSelector(probe: always).choose(server) == Self.remote, "no verifier → never used")
        #expect(await EndpointSelector(probe: always, verifier: { url, id in url == Self.home && id == Self.uuid }).choose(server) == Self.home)
        #expect(await EndpointSelector(probe: always, verifier: { _, _ in false }).preferred(server) == Self.remote)
        // A typed Home address needs no check.
        let typed = ServerConfig(internalURL: Self.home, externalURL: Self.remote)
        #expect(await EndpointSelector(probe: always).choose(typed) == Self.home)
    }

    // MARK: Storage and parsing

    @Test func accountsFromBefore18StillDecode() throws {
        // Without anything found, the saved JSON has no "found" key: the 1.7 shape.
        let account = Account(server: ServerConfig(internalURL: nil, externalURL: Self.remote, name: "Home"),
                              credentials: .longLived("t"))
        let data = try JSONEncoder().encode(account)
        #expect(!String(decoding: data, as: UTF8.self).contains("found"))
        #expect(try JSONDecoder().decode(Account.self, from: data) == account)
        var updated = account
        updated.server.found = FoundAddresses(instanceID: Self.uuid, home: true)
        updated.server.internalURL = Self.home
        let round = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(updated))
        #expect(round == updated)
    }

    @Test func parsesGetConfigAndTxt() throws {
        let json = try JSONValue.parse(Data(#"{"internal_url":"http://192.168.1.38:8123/","external_url":"","location_name":"Woodbine","version":"2026.11.3"}"#.utf8))
        let config = HAConfigInfo(json)
        #expect(config.internalURL == Self.home && config.externalURL == nil && config.locationName == "Woodbine")
        let txt = DiscoveredServer(name: "Home", txt: ["internal_url": "http://192.168.1.38:8123", "uuid": Self.uuid, "location_name": "Woodbine"])
        #expect(txt?.uuid == Self.uuid && txt?.name == "Woodbine")
    }

    // MARK: End to end on the fake server

    @Test func clientAddsHomeAfterConnectingAndSaves() async throws {
        let fake = await DemoData.server()
        await fake.setHAConfig(["location_name": "Woodbine", "version": "2026.11.3",
                                "internal_url": .string(Self.home.absoluteString), "external_url": .string(Self.remote.absoluteString)])
        let saved = Saved()
        let tokens = TokenProvider(account: Account(server: ServerConfig(internalURL: nil, externalURL: Self.remote),
                                                    credentials: .longLived("admin-token")),
                                   persist: { saved.set($0) })
        let client = LaundryClient(tokens: tokens, transportFactory: FakeWebSocket.factory(fake, latency: .milliseconds(5)),
                                   http: FakeHTTP(server: fake), selector: EndpointSelector(probe: { _, _ in true }),
                                   nearby: { [Self.record()] })
        let changed = Saved()
        await client.onServerChange { server in changed.set(Account(server: server, credentials: .demo)) }
        await client.start()
        defer { Task { await client.stop() } }
        // The keychain write comes just before the change callback: wait for both.
        // 90 s is only a failsafe; a starved CI simulator once took ~56 s here.
        let deadline = ContinuousClock.now + .seconds(90)
        while saved.value == nil || changed.value == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(saved.value?.server.internalURL == Self.home)
        #expect(saved.value?.server.homeWasFound == true)
        #expect(changed.value?.server.internalURL == Self.home)
        #expect(await client.account.server.found?.instanceID == Self.uuid)
    }

    @Test func signInCheckSavesNothing() async throws {
        let fake = await DemoData.server()
        await fake.setHAConfig(["location_name": "Woodbine", "version": "2026.11.3",
                                "internal_url": .string(Self.home.absoluteString), "external_url": .null])
        let saved = Saved()
        let tokens = TokenProvider(account: Account(server: ServerConfig(internalURL: nil, externalURL: Self.remote),
                                                    credentials: .longLived("admin-token")),
                                   persist: { saved.set($0) })
        let client = LaundryClient(tokens: tokens, transportFactory: FakeWebSocket.factory(fake, latency: .milliseconds(5)),
                                   http: FakeHTTP(server: fake), selector: EndpointSelector(probe: { _, _ in true }),
                                   nearby: { [Self.record()] })
        try await client.connectOnce()
        try await Task.sleep(for: .milliseconds(300))
        #expect(saved.value == nil)
        await client.stop()
    }

    final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: Account?
        var value: Account? { lock.withLock { _value } }
        func set(_ account: Account) { lock.withLock { _value = account } }
    }
}
