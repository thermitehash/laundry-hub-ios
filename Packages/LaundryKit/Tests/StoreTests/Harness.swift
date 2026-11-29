import FakeHA
import Foundation
import HAClient
import LaundryAPI
import SwiftData
@testable import Store

/// Wires the real client, store and sync engine to an in-memory FakeHA.
@MainActor
final class Harness {
    let server: FakeHAServer
    let store: LaundryStore
    let engine: SyncEngine
    let client: LaundryClient
    let photos: OutboxPhotoStore
    final class Clock: @unchecked Sendable { var now = Date() }
    let clockBox = Clock()
    var clock: Date {
        get { clockBox.now }
        set { clockBox.now = newValue }
    }

    let container: ModelContainer

    init(token: String = "admin-token", server: FakeHAServer? = nil, container: ModelContainer? = nil,
         url: String = "http://fake.local:8123") async throws {
        let server = if let server { server } else { await Harness.smallServer() }
        self.server = server
        let account = Account(server: ServerConfig(internalURL: URL(string: url), externalURL: nil),
                              credentials: .longLived(token))
        let tokens = TokenProvider(account: account, persist: { _ in })
        client = LaundryClient(tokens: tokens, transportFactory: FakeWebSocket.factory(server), http: FakeHTTP(server: server))
        let container = try container ?? CacheSchema.container(appGroup: nil, inMemory: true)
        self.container = container
        store = LaundryStore(container: container)
        photos = OutboxPhotoStore(directory: FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID().uuidString)"))
        let box = clockBox
        engine = SyncEngine(store: store, client: client, now: { box.now })
        engine.photoStore = photos
        engine.deviceName = "Test"
    }

    static func smallServer(clock: @escaping @Sendable () -> Date = { .now }) async -> FakeHAServer {
        let server = FakeHAServer(meta: SnapshotMeta(wardrobe: WardrobeInfo(enabled: true), taxonomy: .standard,
                                                     persons: [Person(entityID: "person.alex", name: "Alex")]),
                                  clock: clock)
        await server.addUser(.init(token: "member-token", role: .member, owner: "person.alex"))
        await server.seed(
            zones: [Zone(id: "darks", type: ZoneType.washBin, name: "Darks", color: [40, 40, 160]),
                    Zone(id: "hang", type: ZoneType.dryType, name: "Hang rod", color: [0, 200, 255])],
            garments: [
                Garment(id: "g1", uids: ["04A1B2C3D4E5F6"], name: "Navy cardigan", owner: "person.alex", washBin: "darks",
                        dryType: "hang", state: "put_away", location: "closet_1",
                        lastSeen: LastSeen(time: HADate.string(.now), station: "closet_1")),
                Garment(id: "g2", uids: ["99AABBCC"], name: "Grey hoodie", owner: "person.sam", washBin: "darks",
                        dryType: "hang", lastSeen: LastSeen(time: HADate.string(.now), station: nil)),
            ],
            unknownTags: [UnknownTag(uid: "11223344", lastSeen: HADate.string(.now))]
        )
        return server
    }

    func start() async throws {
        engine.start()
        try await until("connected and synced") { self.engine.isConnected && self.engine.isListening && self.store.hasData && !self.engine.isSyncing }
    }

    func stop() async {
        engine.stop()
        try? await until("offline") { !self.engine.isConnected }
    }

    func until(_ what: String, timeout: Double = 20, _ condition: @MainActor () -> Bool) async throws {
        // Count only time the process was actually running. CI simulators stall
        // the whole process for 10–30 s at a time; a wall-clock deadline charged
        // that to the test (UntaggedTests timed out in CI after a 13 s stall).
        // Each poll adds at most 50 ms however long it really slept; a
        // generous wall-clock failsafe still ends a real hang.
        var waited: Double = 0
        let failsafe = Date().addingTimeInterval(max(timeout * 6, 120))
        var last = Date()
        while !condition() {
            if waited > timeout || Date() > failsafe { throw TimeoutError(what: what) }
            try await Task.sleep(for: .milliseconds(10))
            let now = Date()
            waited += min(now.timeIntervalSince(last), 0.05)
            last = now
        }
    }

    func mutations() async -> [String] {
        await server.commandLog.map(\.name).filter { !["api_info", "data", "changes"].contains($0) }
    }
}

struct TimeoutError: Error, CustomStringConvertible {
    var what: String
    var description: String { "Timed out waiting for \(what)" }
}
