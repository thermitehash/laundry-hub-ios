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
    /// 1.9: addresses that point at another Home Assistant (or rejected the
    /// sign-in) this run, with the reason for diagnostics. Never used until the
    /// address is edited or the app is launched again.
    private var mismatched: [ServerRoute.Using: String] = [:]
    /// 1.9: a Home address seen on this network that Settings may offer.
    private var homeSuggestion: URL?
    /// 1.9: the identity read on the open connection.
    private var liveIdentity: ServerIdentity?
    private var onStatusChange: (@Sendable (AddressStatus) -> Void)?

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
    public func onStatusChange(_ handler: @escaping @Sendable (AddressStatus) -> Void) { onStatusChange = handler }

    public var addressStatus: AddressStatus {
        AddressStatus(mismatched: Set(mismatched.keys), homeSuggestion: homeSuggestion)
    }

    private func publishStatus() { onStatusChange?(addressStatus) }

    private func markMismatch(_ slot: ServerRoute.Using, _ reason: String) {
        mismatched[slot] = reason
        let other: ServerRoute.Using = slot == .home ? .remote : .home
        diag("connection", "\(slot.rawValue) address points to a different Home Assistant than \(other.rawValue) (\(reason)): not syncing through it", level: .warning)
        publishStatus()
    }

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
                diag("connection", "address finder: saved nothing: \(AddressFinder.whyNothing(server: current, config: config, nearby: records))")
                await self.offerHome(server: current, config: config, nearby: records, generation: started)
                return
            }
            // stop() (sign-out) since: never write the account back.
            guard !Task.isCancelled, await self.generation == started else { return }
            // Only the slots the finder filled, onto the latest config (a Settings
            // edit in the meantime wins).
            let saved = await tokens.modifyServer { server in
                var added = false
                if server.internalURL == nil, updated.homeWasFound { server.internalURL = updated.internalURL; added = true }
                if server.externalURL == nil, updated.remoteWasFound { server.externalURL = updated.externalURL; added = true }
                guard added else { return }
                server.found = updated.found
                if server.pinned != nil, server.pinned?.instanceID.nonEmpty == nil { server.pinned?.instanceID = updated.found?.instanceID }
            }
            let added = [saved.internalURL != current.internalURL ? "Home" : nil,
                         saved.externalURL != current.externalURL ? "Remote" : nil].compactMap { $0 }
            guard !added.isEmpty else { return }
            diag("connection", "address finder: added \(added.joined(separator: " and ")) address")
            await self.serverChanged(saved)
        }
    }

    private func serverChanged(_ server: ServerConfig) {
        onServerChange?(server)
    }

    /// 1.9: the finder couldn't prove the instance, but a record on this network
    /// looks like it (same location name and version) and its address answers.
    private func offerHome(server: ServerConfig, config: HAConfigInfo, nearby: [DiscoveredServer], generation started: Int) async {
        guard let candidate = AddressFinder.suggestHome(server: server, config: config, nearby: nearby) else { return }
        guard await selector.reachable(candidate, timeout: 3), generation == started else {
            diag("connection", "address finder: a nearby Home address didn't answer")
            return
        }
        homeSuggestion = candidate
        diag("connection", "address finder: offering \(ServerRoute.redacted(candidate)) as Home in Settings")
        publishStatus()
    }

    private func finishFinding() { finding = nil }

    /// Settings → Remove on an address the app found. Reconnects when it was in use.
    public func removeFoundAddress(_ which: ServerRoute.Using) async {
        let current = await tokens.current.server
        let updated = AddressFinder.remove(which, from: current)
        guard updated != current else { return }
        await tokens.updateServer(updated)
        onServerChange?(updated)
        if mismatched.removeValue(forKey: which) != nil { publishStatus() }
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
        liveIdentity = nil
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
            let server = await tokens.current.server.excluding(Set(mismatched.keys))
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
        // 1.9: an address that turns out to be another Home Assistant is skipped
        // and the next one tried, so at most one attempt per saved address.
        for _ in 0..<3 {
            let account = await tokens.current
            let usable = account.server.excluding(Set(mismatched.keys))
            // The demo has no network: its selector's probe simulates home or remote.
            let chosen = await selector.choose(usable) ?? (account.isDemo ? URL(string: "http://demo.invalid") : nil)
            guard let base = chosen else {
                if !mismatched.isEmpty {
                    diag("connection", "no reachable address matches the pinned Home Assistant", level: .warning)
                }
                throw HAError.noServerReachable
            }
            let slot = ServerRoute(server: account.server, connected: base).using
            let connection: HAConnection
            do {
                connection = try await authenticate(base: base, account: account)
            } catch let error as HAError where error.isUnauthorized && usable.candidates.count > 1 && slot != nil {
                // The other saved address may still accept it: this one may be another server.
                guard started == generation, !Task.isCancelled else { throw CancellationError() }
                markMismatch(slot!, "rejected the sign-in")
                continue
            }
            // A stop() (or reconnect) happened while connecting: this socket is stale.
            guard started == generation, !Task.isCancelled else {
                await connection.close()
                throw CancellationError()
            }
            switch try await checkIdentity(connection, server: account.server) {
            case .different(let reason):
                await connection.close()
                guard started == generation, !Task.isCancelled else { throw CancellationError() }
                guard let slot else { throw HAError.noServerReachable }
                markMismatch(slot, reason)
                continue
            case .same(let live):
                liveIdentity = live
            }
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
            return
        }
        throw HAError.noServerReachable
    }

    private func authenticate(base: URL, account: Account) async throws -> HAConnection {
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
        return connection
    }

    private enum IdentityCheck { case same(ServerIdentity?), different(String) }

    /// 1.9: the server behind this connection against the pinned identity. The
    /// first connect pins it (saved only while `start()`ed: a sign-in check
    /// keeps it in memory and sign-in saves it). An HA update moves the pin.
    private func checkIdentity(_ connection: HAConnection, server: ServerConfig) async throws -> IdentityCheck {
        let live: ServerIdentity
        do {
            live = try await ServerIdentity.read(connection).0
        } catch let error as HAError where !error.isTransient {
            // A server that refuses get_config or auth/current_user: nothing to
            // compare. Another server couldn't have accepted this token anyway.
            diag("connection", "couldn't read the server identity: \(error.localizedDescription)", level: .warning)
            return .same(nil)
        } catch {
            await connection.close()
            throw error
        }
        let save = runTask != nil
        guard let pinned = server.pinned else {
            var pin = live
            pin.instanceID = server.found?.instanceID.isEmpty == false ? server.found?.instanceID : nil
            await tokens.modifyServer(save: save) { server in
                guard server.pinned == nil else { return }
                if server.cacheServer == nil { server.cacheServer = server.cacheKeyServer }
                server.pinned = pin
            }
            diag("connection", "pinned this Home Assistant (version \(live.version ?? "?"))")
            return .same(live)
        }
        switch live.compare(to: pinned) {
        case .same:
            return .same(live)
        case .upgraded:
            await tokens.modifyServer(save: save) { $0.pinned?.version = live.version }
            diag("connection", "Home Assistant updated \(pinned.version ?? "?") → \(live.version ?? "?")")
            return .same(live)
        case .different(let field):
            return .different("\(field) differs")
        }
    }

    // MARK: Settings (1.9)

    /// Connects once to `url` with the account's credentials (or `token`) and
    /// reads its identity. Saves nothing. An OAuth refresh never goes to `url`.
    private func probe(_ url: URL, token: String? = nil) async throws -> ServerIdentity {
        let account = await tokens.current
        let tokens = tokens
        let refreshBase = base ?? account.server.primary ?? url
        let source: HAConnection.TokenSource = if let token { { token } } else { { try await tokens.accessToken(base: refreshBase) } }
        let connection = HAConnection(transport: transportFactory(websocketURL(for: url)), token: source)
        defer { Task { await connection.close() } }
        do {
            try await connection.connect(timeout: .seconds(15))
            return try await ServerIdentity.read(connection).0
        } catch let error as HAError where error.isUnauthorized {
            throw AddressCheckError.rejected
        } catch let error as AddressCheckError {
            throw error
        } catch {
            diag("connection", "address check: \(ServerRoute.redacted(url)) didn't answer: \(error.localizedDescription)", level: .warning)
            throw AddressCheckError.unreachable(ServerRoute.masked(url))
        }
    }

    /// What a new address must match: the open connection's identity, else the pin.
    private var reference: (identity: ServerIdentity, live: Bool)? {
        get async {
            if case .connected = state, let liveIdentity { return (liveIdentity, true) }
            return await tokens.current.server.pinned.map { ($0, false) }
        }
    }

    /// Settings → Edit / Add: is `url` the same Home Assistant? Connects once with
    /// the existing credentials and compares `get_config`'s location name and
    /// version (and the HA user) with the current connection's. Saves nothing.
    public func checkAddress(_ url: URL, for slot: ServerRoute.Using) async throws {
        let server = await tokens.current.server
        let other: ServerRoute.Using = slot == .home ? .remote : .home
        if let theirs = server.address(other), ServerRoute.sameEndpoint(theirs, url) {
            throw AddressCheckError.duplicate(other)
        }
        guard let reference = await reference else { throw AddressCheckError.noReference }
        let live = try await probe(url)
        let verdict = live.compare(to: reference.identity, strict: reference.live)
        if case .different(let field) = verdict {
            diag("connection", "address check: \(slot.rawValue) refused, \(field) differs from the signed-in Home Assistant", level: .warning)
            throw AddressCheckError.differentServer(name: live.locationName, version: live.version)
        }
        diag("connection", "address check: \(slot.rawValue) \(ServerRoute.redacted(url)) is the same Home Assistant")
    }

    /// Settings → Save / Clear (after `checkAddress` for a new address). Touches
    /// only that slot, then reconnects so the best address is picked again.
    public func setAddress(_ slot: ServerRoute.Using, to url: URL?) async throws {
        let current = await tokens.current.server
        if url == nil, current.address(slot == .home ? .remote : .home) == nil { throw AddressCheckError.bothEmpty }
        let saved = await tokens.modifyServer { $0 = $0.setting(slot, to: url) }
        mismatched[slot] = nil
        if slot == .home { homeSuggestion = nil }
        diag("connection", "\(slot.rawValue) address \(url == nil ? "cleared" : "saved") in Settings")
        onServerChange?(saved)
        publishStatus()
        if runTask != nil { reconnect() }
    }

    /// Settings → Not now on the found-address suggestion.
    public func dismissHomeSuggestion() {
        homeSuggestion = nil
        publishStatus()
    }

    /// Settings → Access token → Replace: validates the new long-lived token by
    /// connecting with it, then saves it. The old token stays on any failure.
    public func replaceToken(_ token: String) async throws {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw AddressCheckError.emptyToken }
        let account = await tokens.current
        guard case .longLived = account.credentials else { throw AddressCheckError.notLongLived }
        let usable = account.server.excluding(Set(mismatched.keys))
        var target: URL?
        if case .connected(let open) = state { target = open } else { target = await selector.choose(usable) }
        guard let target else { throw AddressCheckError.unreachable(nil) }
        let reference = await reference
        let live = try await probe(target, token: token)
        if let reference, case .different(let field) = live.compare(to: reference.identity, strict: reference.live, ignoringUser: true) {
            diag("auth", "token replace refused: \(field) differs", level: .warning)
            throw AddressCheckError.differentServer(name: live.locationName, version: live.version)
        }
        await tokens.replaceLongLivedToken(token, userID: live.userID)
        mismatched.removeAll()
        publishStatus()
        diag("auth", "access token replaced in Settings")
        if runTask != nil { reconnect() }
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

    /// The calendars this Home Assistant has, for "Days come from: a calendar" (1.16). Read from the entity list
    /// HA's own frontend loads; only the calendars' ids and names are kept.
    public func calendars() async throws -> [CalendarChoice] {
        guard let connection else { throw HAError.notConnected }
        return CalendarChoice.fromRegistry(try await connection.send("config/entity_registry/list_for_display"))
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
