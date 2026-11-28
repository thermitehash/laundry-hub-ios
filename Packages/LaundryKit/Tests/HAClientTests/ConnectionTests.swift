import FakeHA
import Foundation
import LaundryAPI
import Testing
@testable import HAClient

@Suite("Websocket connection")
struct ConnectionTests {
    @Test func authAndRequestResponse() async throws {
        let server = FakeHAServer()
        let connection = HAConnection(transport: FakeWebSocket(server: server), token: { "admin-token" })
        try await connection.connect()
        #expect(await connection.isConnected)
        #expect(await connection.haVersion == "2026.11.0")
        let info = try await connection.send(.apiInfo).decode(APIInfo.self)
        #expect(info.apiVersion == 1)
        await connection.close()
        #expect(await !connection.isConnected)
    }

    @Test func invalidTokenIsReported() async throws {
        let connection = HAConnection(transport: FakeWebSocket(server: FakeHAServer()), token: { "nope" })
        await #expect(throws: HAError.authInvalid("Invalid access token or password")) { try await connection.connect() }
    }

    @Test func serverErrorsCarryCodeAndDetails() async throws {
        let server = FakeHAServer()
        await server.seed(zones: [], garments: [Garment(id: "g1", uids: ["04A1B2C3"], name: "A", washBin: "b", dryType: "d")])
        let connection = HAConnection(transport: FakeWebSocket(server: server), token: { "admin-token" })
        try await connection.connect()
        do {
            _ = try await connection.send(LaundryCommand.updateGarment("g1", ["name": "B"]).withIfRev(999))
            Issue.record("expected conflict")
        } catch let error as HAError {
            #expect(error.isConflict)
            #expect(error.conflictRecord?["name"]?.stringValue == "A")
            guard case .server(_, _, let details) = error else { return }
            #expect(details?["kind"]?.stringValue == "garment")
            #expect(details?["record_id"]?.stringValue == "g1")
        }
    }

    @Test func dropFailsPendingAndFinishesSubscriptions() async throws {
        let socket = FakeWebSocket(server: FakeHAServer())
        let connection = HAConnection(transport: socket, token: { "admin-token" })
        try await connection.connect()
        let stream = try await connection.subscribe("laundry_hub/subscribe")
        socket.simulateDrop()
        for await _ in stream {}  // finishes
        await connection.waitUntilClosed()
        await #expect(throws: HAError.notConnected) { try await connection.send(.apiInfo) }
    }

    @Test func websocketURLs() {
        #expect(websocketURL(for: URL(string: "https://ha.example.com")!).absoluteString == "wss://ha.example.com/api/websocket")
        #expect(websocketURL(for: URL(string: "http://192.168.1.5:8123/")!).absoluteString == "ws://192.168.1.5:8123/api/websocket")
    }

    @Test(arguments: [
        ("homeassistant.local:8123", "http://homeassistant.local:8123"),
        ("192.168.1.5:8123", "http://192.168.1.5:8123"),
        ("ha.example.com", "https://ha.example.com"),
        ("https://ha.example.com/lovelace/0?x=1", "https://ha.example.com"),
        ("  https://user:pw@ha.example.com ", "https://ha.example.com"),
    ])
    func serverURLNormalisation(input: String, expected: String) {
        #expect(ServerConfig.normalize(input)?.absoluteString == expected)
    }

    @Test func rejectsNonsense() {
        #expect(ServerConfig.normalize("") == nil)
        #expect(ServerConfig.normalize("ftp://ha") == nil)
    }

    @Test func bonjourTXTRecord() {
        let server = DiscoveredServer(name: "Home", txt: ["internal_url": "http://192.168.1.5:8123", "external_url": "https://ha.example.com",
                                                          "location_name": "Our House", "version": "2026.11.0"])
        #expect(server?.name == "Our House")
        #expect(server?.config.internalURL?.absoluteString == "http://192.168.1.5:8123")
        #expect(server?.config.externalURL?.absoluteString == "https://ha.example.com")
        #expect(DiscoveredServer(name: "x", txt: [:]) == nil)
    }
}
