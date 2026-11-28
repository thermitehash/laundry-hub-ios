import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Testing
@testable import Store

/// Bug 2 (first use): a crash when the phone woke with the app in the
/// background. The crash itself was the BGAppRefreshTask handler (fixed in the
/// app target); these cover the socket and continuation paths around it.
@Suite("Lifecycle: background, wake, reconnect", .serialized)
@MainActor
struct LifecycleTests {
    /// Background → the system kills the socket → foreground, 50 times.
    @Test func backgroundAndWake50Times() async throws {
        let h = try await Harness()
        try await h.start()
        for i in 1...50 {
            await h.engine.suspend()
            await h.server.dropAllConnections()  // whatever the system left open
            await h.server.externalEdit("g1") { $0.name = "Wake \(i)" }
            await h.engine.resume()
            try await h.until("wake \(i) synced") {
                h.engine.isConnected && h.engine.isListening && h.store.garment("g1")?.name == "Wake \(i)"
            }
        }
        try await h.until("one socket") { true }
        #expect(await h.server.openConnections <= 1, "no leaked sockets")
        await h.stop()
    }

    /// The system kills the socket while the app thinks it's connected.
    @Test func socketKilledWithoutSuspendRecovers() async throws {
        let h = try await Harness()
        try await h.start()
        for i in 1...10 {
            await h.server.dropAllConnections()
            await h.server.externalEdit("g1") { $0.name = "Dropped \(i)" }
            await h.engine.resume()
            try await h.until("drop \(i)") { h.engine.isListening && h.store.garment("g1")?.name == "Dropped \(i)" }
        }
        await h.stop()
    }

    @Test func backgroundRefreshWhileSuspendedClosesTheSocketAgain() async throws {
        let h = try await Harness()
        try await h.start()
        await h.engine.suspend()
        try await h.until("closed") { !h.engine.isConnected }
        await h.server.externalEdit("g1") { $0.name = "Changed overnight" }
        let ok = await h.engine.backgroundRefresh(timeout: .seconds(5))
        #expect(ok)
        #expect(h.store.garment("g1")?.name == "Changed overnight")
        try await h.until("socket closed again") { !h.engine.isConnected }
        await h.stop()
    }

    @Test func pendingRequestsFailOnceWhenTheSocketDrops() async throws {
        let server = await Harness.smallServer()
        let socket = FakeWebSocket(server: server, latency: .milliseconds(200))
        let connection = HAConnection(transport: socket, token: { "admin-token" })
        try await connection.connect()
        async let first = capture { try await connection.send(.data) }
        async let second = capture { try await connection.send(.apiInfo) }
        try await Task.sleep(for: .milliseconds(20))
        socket.simulateDrop()
        let results = await [first, second]
        for result in results {
            #expect(throws: HAError.self) { try result.get() }
        }
        await connection.close()  // closing again after the drop is safe
        await connection.close()
        await connection.waitUntilClosed()
    }

    @Test func lateResultAfterTimeoutIsIgnored() async throws {
        let server = await Harness.smallServer()
        let connection = HAConnection(transport: FakeWebSocket(server: server, latency: .milliseconds(150)),
                                      token: { "admin-token" })
        try await connection.connect()
        await #expect(throws: HAError.timeout) { try await connection.send(.apiInfo, timeout: .milliseconds(30)) }
        try await Task.sleep(for: .milliseconds(400))  // the late answer arrives and is dropped
        let info = try await connection.send(.apiInfo)
        #expect(info["api_version"]?.intValue == 1)
        await connection.close()
    }

    @Test func handshakeThatNeverAnswersTimesOut() async throws {
        let connection = HAConnection(transport: SilentTransport(), token: { "t" })
        let start = ContinuousClock.now
        await #expect(throws: HAError.timeout) { try await connection.connect(timeout: .milliseconds(150)) }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    /// Reconnect storms (foreground spam, Retry taps) never double-resume a waiter.
    @Test func concurrentReconnectsAndRetries() async throws {
        let h = try await Harness()
        try await h.start()
        let client = h.client
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<60 {
                group.addTask {
                    if i % 3 == 0 { await client.reconnect() } else { await client.retryNow() }
                }
            }
        }
        await h.engine.resume()
        try await h.until("settled", timeout: 10) { h.engine.isConnected && h.engine.isListening }
        await h.stop()
    }
}

/// A server that accepts the TCP connection and never says anything.
final class SilentTransport: WebSocketTransport, @unchecked Sendable {
    private let stream: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init() { (stream, continuation) = AsyncStream<String>.makeStream() }
    func connect() async throws {}
    func send(_ text: String) async throws {}
    func receive() async throws -> String {
        for await text in stream { return text }
        throw HAError.disconnected
    }
    func close() { continuation.finish() }
}

/// `Result { try await … }` isn't available on every toolchain CI uses.
func capture<T: Sendable>(_ body: () async throws -> T) async -> Result<T, any Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}
