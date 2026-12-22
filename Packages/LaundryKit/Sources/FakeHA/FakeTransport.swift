import Foundation
import HAClient
import LaundryAPI

/// One websocket session on the fake server: HA's auth handshake, then
/// `{id, type, …}` commands answered with `result` messages.
actor FakeSession {
    let server: FakeHAServer
    let send: @Sendable (String) -> Void
    private var user: FakeHAServer.User?
    private var subscriptionKeys: Set<UUID> = []

    init(server: FakeHAServer, send: @escaping @Sendable (String) -> Void) {
        self.server = server
        self.send = send
    }

    func start() { emit(["type": "auth_required", "ha_version": "2026.11.0"]) }

    func receive(_ text: String) async {
        guard let message = try? JSONValue.parse(Data(text.utf8)) else { return }
        guard let user else {
            let token = message["access_token"]?.stringValue ?? ""
            if message["type"]?.stringValue == "auth", let found = await server.user(for: token) {
                self.user = found
                emit(["type": "auth_ok", "ha_version": "2026.11.0"])
            } else {
                emit(["type": "auth_invalid", "message": "Invalid access token or password"])
            }
            return
        }
        guard let id = message["id"]?.intValue, let type = message["type"]?.stringValue else { return }
        if type == "auth/current_user" {
            emit(["id": .number(Double(id)), "type": "result", "success": true,
                  "result": ["id": .string(user.id), "name": .string(user.name), "is_admin": .bool(user.role == .admin)]])
            return
        }
        if type == "get_config" {
            emit(["id": .number(Double(id)), "type": "result", "success": true, "result": await server.haConfig])
            return
        }
        if type == "config/entity_registry/list_for_display" {
            emit(["id": .number(Double(id)), "type": "result", "success": true,
                  "result": ["entity_categories": [:], "entities": await server.entities]])
            return
        }
        guard type.hasPrefix("laundry_hub/") else {
            emitError(id, code: "unknown_command", message: "Unknown command.")
            return
        }
        var params = message.objectValue ?? [:]
        params["id"] = nil
        params["type"] = nil
        let command = LaundryCommand(String(type.dropFirst("laundry_hub/".count)), params)
        if command.name == "subscribe" {
            if await server.failAllCommands {
                emitError(id, code: "unavailable", message: "simulated outage")
                return
            }
            let key = UUID()
            subscriptionKeys.insert(key)
            await server.addSubscriber(key, id: id, user: user, send: send)
            emit(["id": .number(Double(id)), "type": "result", "success": true, "result": .null])
            return
        }
        do {
            let result = try await server.handle(command, user: user)
            emit(["id": .number(Double(id)), "type": "result", "success": true, "result": result])
        } catch let failure as FakeHAServer.Failure {
            var error: [String: JSONValue] = ["code": .string(failure.code), "message": .string(failure.message)]
            if let current = failure.current { error["current"] = current }
            if let kind = failure.kind { error["kind"] = .string(kind) }
            if let recordID = failure.recordID { error["record_id"] = .string(recordID) }
            emit(["id": .number(Double(id)), "type": "result", "success": false, "error": .object(error)])
        } catch {
            emitError(id, code: "invalid_format", message: "\(error)")
        }
    }

    func close() async {
        await server.removeSubscribers(subscriptionKeys)
        subscriptionKeys.removeAll()
    }

    private func emitError(_ id: Int, code: String, message: String) {
        emit(["id": .number(Double(id)), "type": "result", "success": false,
              "error": ["code": .string(code), "message": .string(message)]])
    }

    private func emit(_ value: JSONValue) {
        if let data = try? value.data() { send(String(decoding: data, as: UTF8.self)) }
    }
}

/// `WebSocketTransport` connected to a `FakeHAServer`.
public final class FakeWebSocket: WebSocketTransport, @unchecked Sendable {
    private let server: FakeHAServer
    private let inbox: AsyncStream<String>
    private let inboxContinuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var iterator: AsyncStream<String>.Iterator
    private var session: FakeSession?
    private var closed = false
    private let socketID = UUID()
    private let outbox: AsyncStream<String>
    private let outboxContinuation: AsyncStream<String>.Continuation
    /// Artificial latency per message (demo mode feels more real with a little).
    public var latency: Duration

    public init(server: FakeHAServer, latency: Duration = .zero) {
        self.server = server
        self.latency = latency
        (inbox, inboxContinuation) = AsyncStream<String>.makeStream()
        (outbox, outboxContinuation) = AsyncStream<String>.makeStream()
        iterator = inbox.makeAsyncIterator()
    }

    public static func factory(_ server: FakeHAServer, latency: Duration = .zero) -> TransportFactory {
        { _ in FakeWebSocket(server: server, latency: latency) }
    }

    public func connect() async throws {
        let continuation = inboxContinuation
        let session = await server.attach { text in continuation.yield(text) }
        lock.withLock { self.session = session }
        await server.registerSocket(socketID) { [weak self] in self?.close() }
        await session.start()
        // Client → server messages are handled one at a time, in order.
        let outbox = outbox
        let latency = latency
        Task {
            for await text in outbox {
                if latency > .zero { try? await Task.sleep(for: latency) }
                await session.receive(text)
            }
        }
    }

    public func send(_ text: String) async throws {
        let (session, isClosed) = lock.withLock { (self.session, closed) }
        guard session != nil, !isClosed else { throw HAError.disconnected }
        outboxContinuation.yield(text)
    }

    public func receive() async throws -> String {
        // Only HAConnection's single receive loop calls this.
        var iterator = lock.withLock { self.iterator }
        let next = await iterator.next()
        lock.withLock { self.iterator = iterator }
        guard let next else { throw HAError.disconnected }
        return next
    }

    public func close() {
        let session = lock.withLock { () -> FakeSession? in
            closed = true
            return self.session
        }
        inboxContinuation.finish()
        outboxContinuation.finish()
        let server = server
        let socketID = socketID
        Task {
            await server.unregisterSocket(socketID)
            if let session { await session.close() }
        }
    }

    /// Drop the connection as a network failure would.
    public func simulateDrop() { close() }
}

/// HTTP served by the fake server (OAuth token endpoint, photo upload/download).
public struct FakeHTTP: HTTPTransport {
    public let server: FakeHAServer
    public init(server: FakeHAServer) { self.server = server }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if await server.failAllCommands { throw HAError.disconnected }
        let (status, data) = await server.http(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, response)
    }
}

/// Serves the fake server to `URLSession` (for code that only takes a session,
/// such as `HAAuth.exchange`). Register with `URLSessionConfiguration.protocolClasses`.
public final class FakeHAURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) public static var server: FakeHAServer?

    override public class func canInit(with request: URLRequest) -> Bool { server != nil }
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override public func startLoading() {
        guard let server = Self.server else { return }
        var request = self.request
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            request.httpBody = data
        }
        let box = Box(request: request, client: client, owner: self)
        Task {
            let (status, data) = await server.http(box.request)
            let response = HTTPURLResponse(url: box.request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            box.client?.urlProtocol(box.owner, didReceive: response, cacheStoragePolicy: .notAllowed)
            box.client?.urlProtocol(box.owner, didLoad: data)
            box.client?.urlProtocolDidFinishLoading(box.owner)
        }
    }

    override public func stopLoading() {}

    private struct Box: @unchecked Sendable {
        let request: URLRequest
        let client: (any URLProtocolClient)?
        let owner: URLProtocol
    }

    public static func session(for server: FakeHAServer) -> URLSession {
        Self.server = server
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeHAURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}
