import Foundation
import LaundryAPI

/// HTTP for photos. URLSession in the app; FakeHA in tests and demo mode.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTP: HTTPTransport {
    public let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw HAError.badResponse("not HTTP") }
            return (data, http)
        } catch let error as URLError {
            throw error.code == .timedOut ? HAError.timeout : HAError.disconnected
        }
    }
}

public enum ConnectionState: Sendable, Equatable {
    case offline
    case connecting
    case connected(base: URL)
    /// Credentials were rejected: the user has to sign in again.
    case signedOut(String)

    /// For the diagnostics log (no URLs or messages).
    var label: String {
        switch self {
        case .offline: "offline"
        case .connecting: "connecting"
        case .connected: "connected"
        case .signedOut: "signed out"
        }
    }
}

/// The Home Assistant user behind the token.
public struct HAUser: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var isAdmin: Bool

    public init(id: String, name: String, isAdmin: Bool) {
        self.id = id
        self.name = name
        self.isAdmin = isAdmin
    }
}

/// The app's connection to Home Assistant: chooses the internal or external
/// URL, authenticates, reconnects with backoff and serves photo HTTP.
public actor LaundryClient {
    private let tokens: TokenProvider
    private let transportFactory: TransportFactory
    private let http: any HTTPTransport
    private let selector: EndpointSelector
    private var connection: HAConnection?
    private var base: URL?
    private var runTask: Task<Void, Never>?
    private var stateContinuations: [UUID: AsyncStream<ConnectionState>.Continuation] = [:]
    public private(set) var state: ConnectionState = .offline
    private var wake: (id: UUID, continuation: CheckedContinuation<Void, Never>)?
    /// The connect in progress, shared so the reconnect loop and a background
    /// refresh never open two sockets at once.
    private var opening: Task<Void, any Error>?
    /// Bumped by `stop()`: a connect that started before it must not take over.
    private var generation = 0
    /// 1.8: what's announced on the local network (Bonjour). Nil turns the
    /// address finder off (tests, the demo).
    public typealias Nearby = @Sendable () async -> [DiscoveredServer]
    private let nearby: Nearby?
    private var finding: Task<Void, Never>?
    /// Called after the finder saved a new address (Settings refreshes from it).
    private var onServerChange: (@Sendable (ServerConfig) -> Void)?

    public init(tokens: TokenProvider, transportFactory: @escaping TransportFactory = URLSessionWebSocketTransport.factory,
                http: any HTTPTransport = URLSessionHTTP(), selector: EndpointSelector = EndpointSelector(),
                nearby: Nearby? = nil) {
        self.tokens = tokens
        self.transportFactory = transportFactory
        self.http = http
        self.selector = selector
        self.nearby = nearby
    }

    public func onServerChange(_ handler: @escaping @Sendable (ServerConfig) -> Void) { onServerChange = handler }

    /// After a connect: fill a missing Home or Remote address (`AddressFinder`).
    /// Once per connection, in the background; failures only log. Only while
    /// `start()`ed: a sign-in check (`connectOnce`) must not save anything.
    private func findAddresses(on connection: HAConnection) {
        guard let nearby, runTask != nil, finding == nil else { return }
        let started = generation
        finding = Task {
            defer { self.finishFinding() }
            let account = await tokens.current
            guard !account.isDemo, AddressFinder.needsLookup(account.server) else { return }
            guard let json = try? await connection.send("get_config", timeout: .seconds(10)) else {
                diag("connection", "address finder: get_config failed", level: .warning)
                return
            }
            let config = HAConfigInfo(json)
            let records = await nearby()
            let current = await tokens.current.server
            guard let updated = AddressFinder.propose(server: current, config: config, nearby: records) else {
                diag("connection", "address finder: nothing to add (\(records.count) nearby)")
                return
            }
            // stop() (sign-out) since: never write the account back.
            guard !Task.isCancelled, await self.generation == started else { return }
            await tokens.updateServer(updated)
            let added = [updated.internalURL != current.internalURL ? "Home" : nil,
                         updated.externalURL != current.externalURL ? "Remote" : nil].compactMap { $0 }
            diag("connection", "address finder: added \(added.joined(separator: " and ")) address")
            self.onServerChange?(updated)
        }
    }

    private func finishFinding() { finding = nil }

    /// Settings → Remove on an address the app found. Reconnects when it was in use.
    public func removeFoundAddress(_ which: ServerRoute.Using) async {
        let current = await tokens.current.server
        let updated = AddressFinder.remove(which, from: current)
        guard updated != current else { return }
        await tokens.updateServer(updated)
        onServerChange?(updated)
        let removed = which == .home ? current.internalURL : current.externalURL
        if let base, let removed, ServerRoute.sameEndpoint(base, removed) { reconnect() }
    }

    public var account: Account { get async { await tokens.current } }
    public var baseURL: URL? { base }

    public func states() -> AsyncStream<ConnectionState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<ConnectionState>.makeStream(bufferingPolicy: .bufferingNewest(10))
        continuation.yield(state)
        stateContinuations[id] = continuation
        continuation.onTermination = { _ in Task { await self.removeContinuation(id) } }
        return stream
    }

    private func removeContinuation(_ id: UUID) { stateContinuations[id] = nil }

    private func setState(_ new: ConnectionState) {
        guard new != state else { return }
        diag("connection", "\(state.label) → \(new.label)")
        state = new
        for continuation in stateContinuations.values { continuation.yield(new) }
    }

    /// Connect once (used by sign-in checks). Throws instead of retrying.
    public func connectOnce() async throws {
        if connection != nil, case .connected = state { return }
        setState(.connecting)
        do {
            try await open()
        } catch {
            setState((error as? HAError)?.isUnauthorized == true ? .signedOut(error.localizedDescription) : .offline)
            throw error
        }
    }

    /// Keep a connection up until `stop()`, reconnecting with backoff.
    public func start() {
        guard runTask == nil else { return }
        runTask = Task { await self.runLoop() }
    }

    public func stop() {
        generation += 1
        finding?.cancel()
        runTask?.cancel()
        runTask = nil
        opening?.cancel()
        opening = nil
        if let connection { Task { await connection.close() } }
        connection = nil
        setState(.offline)
        retryNow()
    }

    /// Close the socket and open a fresh one now (foreground after sleep,
    /// compatibility Retry). The system may have killed the old socket while
    /// the app was suspended without telling us.
    public func reconnect() {
        stop()
        start()
    }

    /// The phone's network changed (Wi-Fi ↔ cellular, joined or left home Wi-Fi).
    /// Offline: try again now. Connected: switch when the other address is now
    /// the right one (home answers, or home stopped answering), so Settings shows
    /// the address actually in use without a relaunch.
    public func networkChanged() async {
        switch state {
        case .offline, .connecting:
            diag("connection", "network changed; retrying now")
            retryNow()
        case .connected(let current):
            let server = await tokens.current.server
            guard let preferred = await selector.preferred(server) else { return }
            // Still connected to the same socket after the probe?
            guard case .connected(let still) = state, still == current else { return }
            if !ServerRoute.sameEndpoint(preferred, current) {
                diag("connection", "network changed; switching to \(ServerRoute(server: server, connected: preferred).using?.rawValue ?? "server")")
                reconnect()
            }
        case .signedOut:
            break
        }
    }

    /// Skip the current backoff wait (app came to the foreground, network back).
    public func retryNow() {
        guard let wake else { return }
        self.wake = nil
        wake.continuation.resume()
    }

    private func wakeUp(_ id: UUID) {
        guard wake?.id == id else { return }  // a newer wait isn't cut short by an old timer
        retryNow()
    }

    private func runLoop() async {
        var attempt = 0
        while !Task.isCancelled {
            if connection == nil || state == .offline {
                setState(.connecting)
                do {
                    try await open()
                    if Task.isCancelled { return }
                    attempt = 0
                } catch let error as HAError where error.isUnauthorized {
                    if Task.isCancelled { return }
                    setState(.signedOut(error.localizedDescription))
                    return
                } catch {
                    // A stop()/reconnect() cancelled this loop: a newer loop owns the state now.
                    if Task.isCancelled { return }
                    diag("connection", "connect failed: \(error.localizedDescription)", level: .warning)
                    setState(.offline)
                }
            }
            if case .connected = state, let connection {
                await connection.waitUntilClosed()
                // The old socket of a reconnect finished closing: never touch the new one.
                if Task.isCancelled { return }
                guard self.connection === connection else { continue }
                self.connection = nil
                setState(.offline)
                continue
            }
            attempt += 1
            await backoff(attempt)
        }
    }

    private func backoff(_ attempt: Int) async {
        let seconds = min(60.0, pow(2.0, Double(min(attempt, 6)))) * Double.random(in: 0.8...1.2)
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                retryNow()  // never leave an older waiter hanging
                wake = (id, continuation)
                Task {
                    try? await Task.sleep(for: .seconds(seconds))
                    self.wakeUp(id)
                }
            }
        } onCancel: {
            Task { await self.wakeUp(id) }
        }
    }

    /// One connect at a time; concurrent callers wait for the same attempt.
    private func open() async throws {
        if let opening { return try await opening.value }
        let started = generation
        let task = Task { try await self.openConnection(generation: started) }
        opening = task
        defer { if opening == task { opening = nil } }
        try await task.value
    }

    private func openConnection(generation started: Int) async throws {
        let account = await tokens.current
        // The demo has no network: its selector's probe simulates home or remote.
        let chosen = await selector.choose(account.server) ?? (account.isDemo ? URL(string: "http://demo.invalid") : nil)
        guard let base = chosen else { throw HAError.noServerReachable }
        let tokens = tokens
        let makeConnection = { [transportFactory] in
            HAConnection(transport: transportFactory(websocketURL(for: base)),
                         token: { try await tokens.accessToken(base: base) })
        }
        var connection = makeConnection()
        do {
            try await connection.connect()
        } catch let error as HAError where error.isUnauthorized {
            // The access token may have been revoked early: refresh once.
            guard case .oauth = account.credentials else { throw error }
            try await tokens.invalidate(base: base)
            connection = makeConnection()
            try await connection.connect()
        }
        // A stop() (or reconnect) happened while connecting: this socket is stale.
        guard started == generation, !Task.isCancelled else {
            await connection.close()
            throw CancellationError()
        }
        self.connection = connection
        self.base = base
        let route = ServerRoute(server: account.server, connected: base)
        diag("connection", "using \(route.using?.rawValue ?? "server") \(ServerRoute.redacted(base))")
        setState(.connected(base: base))
        findAddresses(on: connection)
    }

    // MARK: Commands

    public func send(_ command: LaundryCommand, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        guard let connection else { throw HAError.notConnected }
        return try await connection.send(command, timeout: timeout)
    }

    public func send<T: Decodable & Sendable>(_ command: LaundryCommand, as type: T.Type,
                                              timeout: Duration = .seconds(30)) async throws -> T {
        let json = try await send(command, timeout: timeout)
        do { return try json.decode(T.self) } catch {
            throw HAError.badResponse("\(command.name): \(error)")
        }
    }

    /// HA's `auth/current_user`: who this token belongs to (the cache is keyed by it).
    public func currentUser() async throws -> HAUser {
        guard let connection else { throw HAError.notConnected }
        let json = try await connection.send("auth/current_user")
        guard let id = json["id"]?.stringValue else { throw HAError.badResponse("auth/current_user") }
        return HAUser(id: id, name: json["name"]?.stringValue ?? "", isAdmin: json["is_admin"]?.boolValue ?? false)
    }

    public func subscribe() async throws -> AsyncStream<JSONValue> {
        guard let connection else { throw HAError.notConnected }
        return try await connection.subscribe(LaundryCommand.subscribe.type)
    }

    // MARK: HTTP (photos)

    /// GET a signed photo path (`/api/laundry_hub/photos/x.jpg?authSig=…`) or absolute URL.
    public func download(_ path: String) async throws -> Data {
        guard let base else { throw HAError.notConnected }
        guard let url = URL(string: path, relativeTo: base)?.absoluteURL else { throw HAError.badResponse(path) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await http.data(for: request)
        guard response.statusCode == 200 else {
            throw HAError.http(status: response.statusCode, message: "photo download failed")
        }
        return data
    }

    /// HA's REST `GET /api/states/<entity_id>` (any signed-in user may read it).
    /// Used for v0.3.9's `sensor.laundry_hub_clean_to_put_away`.
    public func entityState(_ entityID: String) async throws -> JSONValue {
        guard let base else { throw HAError.notConnected }
        var request = URLRequest(url: base.appending(path: "api/states/\(entityID)"))
        request.timeoutInterval = 20
        request.setValue("Bearer \(try await tokens.accessToken(base: base))", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.data(for: request)
        guard response.statusCode == 200 else {
            throw HAError.http(status: response.statusCode, message: "\(entityID) not readable")
        }
        return try JSONValue.parse(data)
    }

    /// POST /api/laundry_hub/photos (multipart: garment_id, file). Returns the garment view.
    public func uploadPhoto(garmentID: String, jpeg: Data) async throws -> JSONValue {
        guard let base else { throw HAError.notConnected }
        let boundary = "LaundryHub-\(UUID().uuidString)"
        var request = URLRequest(url: base.appending(path: "api/laundry_hub/photos"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try await tokens.accessToken(base: base))", forHTTPHeaderField: "Authorization")
        request.httpBody = Multipart.body(boundary: boundary, fields: ["garment_id": garmentID],
                                          file: (name: "file", filename: "photo.jpg", type: "image/jpeg", data: jpeg))
        let (data, response) = try await http.data(for: request)
        let json = (try? JSONValue.parse(data)) ?? .null
        guard response.statusCode == 200 else {
            if response.statusCode == 400, let code = json["code"]?.stringValue {
                throw HAError.server(code: code, message: json["message"]?.stringValue ?? "Upload refused", details: json)
            }
            throw HAError.http(status: response.statusCode,
                               message: json["message"]?.stringValue ?? "Upload failed")
        }
        return json
    }
}

enum Multipart {
    static func body(boundary: String, fields: [String: String],
                     file: (name: String, filename: String, type: String, data: Data)) -> Data {
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(key)\"")
            line("")
            line(value)
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"\(file.name)\"; filename=\"\(file.filename)\"")
        line("Content-Type: \(file.type)")
        line("")
        body.append(file.data)
        line("")
        line("--\(boundary)--")
        return body
    }
}
