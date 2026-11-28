import Foundation
import LaundryAPI

/// One authenticated Home Assistant websocket: request/response by `id` and
/// subscriptions as async streams. Reconnecting is `ConnectionSupervisor`'s job;
/// when the socket drops, pending requests fail with `.disconnected` and
/// subscription streams finish.
public actor HAConnection {
    public typealias TokenSource = @Sendable () async throws -> String

    private let transport: any WebSocketTransport
    private let token: TokenSource
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    private var subscriptions: [Int: AsyncStream<JSONValue>.Continuation] = [:]
    private var receiveTask: Task<Void, Never>?
    public private(set) var isConnected = false
    public private(set) var haVersion: String?
    private var closedHandlers: [@Sendable () -> Void] = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []

    public init(transport: any WebSocketTransport, token: @escaping TokenSource) {
        self.transport = transport
        self.token = token
    }

    /// Open the socket and authenticate. A server that never answers the
    /// handshake fails after `timeout` instead of hanging the reconnect loop.
    public func connect(timeout: Duration = .seconds(15)) async throws {
        let transport = transport
        let fired = OnceFlag()
        let timer = Task {
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            fired.set()
            transport.close()  // makes the pending receive throw
        }
        defer { timer.cancel() }
        do {
            try await handshake()
        } catch {
            throw fired.isSet ? HAError.timeout : error
        }
    }

    private func handshake() async throws {
        try await transport.connect()
        let hello = try await receiveJSON()
        guard hello["type"]?.stringValue == "auth_required" else {
            throw HAError.badResponse("expected auth_required")
        }
        haVersion = hello["ha_version"]?.stringValue
        let accessToken = try await token()
        try await sendJSON(["type": "auth", "access_token": .string(accessToken)])
        let reply = try await receiveJSON()
        switch reply["type"]?.stringValue {
        case "auth_ok":
            isConnected = true
            startReceiving()
        case "auth_invalid":
            transport.close()
            throw HAError.authInvalid(reply["message"]?.stringValue ?? "invalid token")
        default:
            transport.close()
            throw HAError.badResponse("unexpected auth reply")
        }
    }

    public func onClose(_ handler: @escaping @Sendable () -> Void) {
        closedHandlers.append(handler)
    }

    /// Returns when the socket closes (immediately if it isn't open).
    public func waitUntilClosed() async {
        guard isConnected else { return }
        await withCheckedContinuation { closeWaiters.append($0) }
    }

    public func close() {
        transport.close()
        tearDown()
    }

    /// Send a command and wait for its result.
    public func send(_ type: String, _ params: [String: JSONValue] = [:],
                     timeout: Duration = .seconds(30)) async throws -> JSONValue {
        guard isConnected else { throw HAError.notConnected }
        let id = nextID
        nextID += 1
        var message = params
        message["id"] = .number(Double(id))
        message["type"] = .string(type)
        let payload = JSONValue.object(message)

        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.fail(id, HAError.timeout)
        }
        defer { timeoutTask.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do { try await self.sendJSON(payload) } catch { self.fail(id, HAError.disconnected) }
            }
        }
    }

    public func send(_ command: LaundryCommand, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await send(command.type, command.params, timeout: timeout)
    }

    /// Start a subscription. Events arrive on the stream until the socket closes.
    public func subscribe(_ type: String, _ params: [String: JSONValue] = [:]) async throws -> AsyncStream<JSONValue> {
        guard isConnected else { throw HAError.notConnected }
        let id = nextID
        let (stream, continuation) = AsyncStream<JSONValue>.makeStream(bufferingPolicy: .bufferingNewest(500))
        subscriptions[id] = continuation
        do {
            _ = try await send(type, params)  // takes `id`
        } catch {
            subscriptions[id] = nil
            continuation.finish()
            throw error
        }
        return stream
    }

    // MARK: Internals

    private func fail(_ id: Int, _ error: any Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func sendJSON(_ value: JSONValue) async throws {
        let text = String(decoding: try value.data(), as: UTF8.self)
        try await transport.send(text)
    }

    private func receiveJSON() async throws -> JSONValue {
        let text = try await transport.receive()
        return try JSONValue.parse(Data(text.utf8))
    }

    private func startReceiving() {
        receiveTask = Task { [transport] in
            while !Task.isCancelled {
                do {
                    let text = try await transport.receive()
                    guard let json = try? JSONValue.parse(Data(text.utf8)) else { continue }
                    // HA may coalesce messages into an array.
                    for message in json.arrayValue ?? [json] { self.dispatch(message) }
                } catch {
                    self.tearDown()
                    return
                }
            }
        }
    }

    private func dispatch(_ message: JSONValue) {
        guard let id = message["id"]?.intValue else { return }
        switch message["type"]?.stringValue {
        case "result":
            guard let continuation = pending.removeValue(forKey: id) else { return }
            if message["success"]?.boolValue == true {
                continuation.resume(returning: message["result"] ?? .null)
            } else {
                let error = message["error"]
                continuation.resume(throwing: HAError.server(
                    code: error?["code"]?.stringValue ?? "unknown_error",
                    message: error?["message"]?.stringValue ?? "Unknown error",
                    details: error
                ))
            }
        case "event":
            subscriptions[id]?.yield(message["event"] ?? .null)
        default:
            break
        }
    }

    private func tearDown() {
        guard isConnected || !pending.isEmpty || !subscriptions.isEmpty else { return }
        isConnected = false
        receiveTask?.cancel()
        for (_, continuation) in pending { continuation.resume(throwing: HAError.disconnected) }
        pending.removeAll()
        for (_, continuation) in subscriptions { continuation.finish() }
        subscriptions.removeAll()
        for handler in closedHandlers { handler() }
        for waiter in closeWaiters { waiter.resume() }
        closeWaiters.removeAll()
    }
}

/// A thread-safe flag that is set at most once.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
