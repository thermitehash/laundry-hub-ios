import Foundation

/// Home Assistant's OAuth2 / IndieAuth flow.
///
/// HA requires `client_id` to be an https URL whose page declares the redirect
/// URI with `<link rel="redirect_uri">` (docs/client/index.html, hosted on
/// GitHub Pages). The app opens `/auth/authorize` in ASWebAuthenticationSession
/// and exchanges the returned code at `/auth/token`.
public enum HAAuth {
    public static let clientID = "https://thermitehash.github.io/laundry-hub-ios/client/"
    public static let redirectURI = "laundryhub://auth"
    public static let callbackScheme = "laundryhub"

    public static func authorizeURL(base: URL, state: String, clientID: String = clientID,
                                    redirectURI: String = redirectURI) -> URL {
        var components = URLComponents(url: base.appending(path: "auth/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    /// Pull `code` out of `laundryhub://auth?code=…&state=…`, checking `state`.
    public static func code(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw HAError.authInvalid(error)
        }
        guard items.first(where: { $0.name == "state" })?.value == expectedState else {
            throw HAError.authInvalid("state mismatch")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw HAError.authInvalid("no code")
        }
        return code
    }

    public static func exchange(code: String, base: URL, clientID: String = clientID,
                                session: URLSession = .shared, now: Date = .now) async throws -> TokenSet {
        let json = try await postToken(base: base, session: session, form: [
            "grant_type": "authorization_code", "code": code, "client_id": clientID,
        ])
        guard let refresh = json.refreshToken else { throw HAError.badResponse("no refresh_token") }
        return TokenSet(accessToken: json.accessToken, refreshToken: refresh,
                        expiresAt: now.addingTimeInterval(json.expiresIn), clientID: clientID)
    }

    public static func refresh(_ tokens: TokenSet, base: URL, session: URLSession = .shared,
                               now: Date = .now) async throws -> TokenSet {
        let json = try await postToken(base: base, session: session, form: [
            "grant_type": "refresh_token", "refresh_token": tokens.refreshToken, "client_id": tokens.clientID,
        ])
        var updated = tokens
        updated.accessToken = json.accessToken
        updated.expiresAt = now.addingTimeInterval(json.expiresIn)
        return updated
    }

    /// Best effort: revoke the refresh token on sign-out.
    public static func revoke(_ tokens: TokenSet, base: URL, session: URLSession = .shared) async {
        var request = URLRequest(url: base.appending(path: "auth/revoke"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(["token": tokens.refreshToken])
        _ = try? await session.data(for: request)
    }

    struct TokenResponse: Decodable {
        var accessToken: String
        var refreshToken: String?
        var expiresIn: TimeInterval

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
        }
    }

    static func postToken(base: URL, session: URLSession, form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: base.appending(path: "auth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(form)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error_description"]
            if status == 400 || status == 403 { throw HAError.authInvalid(message ?? "token request refused") }
            throw HAError.http(status: status, message: message ?? "token request failed")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    static func formBody(_ form: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)!
    }
}

public struct TokenSet: Codable, Sendable, Hashable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var clientID: String

    public init(accessToken: String, refreshToken: String, expiresAt: Date, clientID: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.clientID = clientID
    }

    public func needsRefresh(now: Date = .now, margin: TimeInterval = 60) -> Bool {
        expiresAt.timeIntervalSince(now) < margin
    }
}

public enum Credentials: Codable, Sendable, Hashable {
    case oauth(TokenSet)
    /// Advanced: a long-lived access token from the HA profile page.
    case longLived(String)
    /// Demo mode: the in-app fake server, no network.
    case demo
}

/// Where Home Assistant lives. The internal URL is tried first, then the
/// external one (see `EndpointSelector`).
public struct ServerConfig: Codable, Sendable, Hashable {
    public var internalURL: URL?
    public var externalURL: URL?
    public var name: String?
    /// 1.8: which address the app added by itself, and the Home Assistant
    /// instance (its uuid) both were checked against. Nil on accounts from
    /// before 1.8 and when nothing was found.
    public var found: FoundAddresses?
    /// 1.9: the Home Assistant this account belongs to, pinned on the first
    /// successful connect. Nil on older accounts until they next connect.
    public var pinned: ServerIdentity?
    /// 1.9: the server part of the cache's key, frozen when the identity is
    /// pinned (or an address is first edited), so adding or editing an address
    /// never wipes the cache or the outbox. Nil: derived from `primary` as before.
    public var cacheServer: String?

    public init(internalURL: URL?, externalURL: URL?, name: String? = nil, found: FoundAddresses? = nil,
                pinned: ServerIdentity? = nil, cacheServer: String? = nil) {
        self.internalURL = internalURL
        self.externalURL = externalURL
        self.name = name
        self.found = found
        self.pinned = pinned
        self.cacheServer = cacheServer
    }

    /// The server part of the cache key (the 1.0–1.8 formula until frozen).
    public var cacheKeyServer: String {
        cacheServer ?? (primary?.absoluteString ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// The address saved in a slot.
    public func address(_ slot: ServerRoute.Using) -> URL? {
        slot == .home ? internalURL : externalURL
    }

    /// The same config without the given addresses (the client skips addresses
    /// that point at another Home Assistant).
    public func excluding(_ slots: Set<ServerRoute.Using>) -> ServerConfig {
        var copy = self
        if slots.contains(.home) { copy.internalURL = nil }
        if slots.contains(.remote) { copy.externalURL = nil }
        return copy
    }

    /// 1.9 Settings → Edit / Add / Clear: changes only that slot. A typed address
    /// is never "found"; clearing remembers not to add it back by itself.
    public func setting(_ slot: ServerRoute.Using, to url: URL?) -> ServerConfig {
        var copy = self
        if copy.cacheServer == nil { copy.cacheServer = cacheKeyServer }
        var marks = copy.found
        switch slot {
        case .home:
            copy.internalURL = url
            marks?.home = false
            if url == nil {
                if marks == nil { marks = FoundAddresses(instanceID: "") }
                marks?.removedHome = true
            }
        case .remote:
            copy.externalURL = url
            marks?.remote = false
            if url == nil {
                if marks == nil { marks = FoundAddresses(instanceID: "") }
                marks?.removedRemote = true
            }
        }
        copy.found = marks
        return copy
    }

    /// The Home address was added automatically (not typed at sign-in).
    public var homeWasFound: Bool { internalURL != nil && found?.home == true }
    /// The Remote address was added automatically (not typed at sign-in).
    public var remoteWasFound: Bool { externalURL != nil && found?.remote == true }

    public var candidates: [URL] { [internalURL, externalURL].compactMap { $0 } }
    public var primary: URL? { internalURL ?? externalURL }

    /// Normalise typed input: add https:// (or http:// for .local / IPs), drop paths.
    public static func normalize(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            let host = value.split(separator: "/").first.map(String.init) ?? value
            let isLocal = host.hasSuffix(".local") || host.hasSuffix(".local:8123")
                || host.first?.isNumber == true || host.hasPrefix("homeassistant")
            value = (isLocal ? "http://" : "https://") + value
        }
        guard var components = URLComponents(string: value), let scheme = components.scheme,
              ["http", "https"].contains(scheme.lowercased()), components.host?.isEmpty == false
        else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }
}

/// What `AddressFinder` added to a `ServerConfig`. `removedHome`/`removedRemote`
/// remember a "Remove" in Settings so the address isn't added straight back.
public struct FoundAddresses: Codable, Sendable, Hashable {
    /// Home Assistant's instance id (the `uuid` it announces over Bonjour).
    public var instanceID: String
    public var home: Bool
    public var remote: Bool
    public var removedHome: Bool
    public var removedRemote: Bool

    public init(instanceID: String, home: Bool = false, remote: Bool = false,
                removedHome: Bool = false, removedRemote: Bool = false) {
        self.instanceID = instanceID
        self.home = home
        self.remote = remote
        self.removedHome = removedHome
        self.removedRemote = removedRemote
    }
}

/// Everything needed to talk to one Home Assistant. Stored in the Keychain.
public struct Account: Codable, Sendable, Hashable {
    public var server: ServerConfig
    public var credentials: Credentials

    public init(server: ServerConfig, credentials: Credentials) {
        self.server = server
        self.credentials = credentials
    }

    public var isDemo: Bool { credentials == .demo }
}

/// Hands out valid access tokens, refreshing OAuth tokens shortly before they
/// expire. Concurrent callers share one refresh.
public actor TokenProvider {
    private var account: Account
    private let session: URLSession
    private let persist: @Sendable (Account) -> Void
    private var refreshing: Task<TokenSet, any Error>?
    private let now: @Sendable () -> Date

    public init(account: Account, session: URLSession = .shared,
                now: @escaping @Sendable () -> Date = { .now },
                persist: @escaping @Sendable (Account) -> Void) {
        self.account = account
        self.session = session
        self.persist = persist
        self.now = now
    }

    public var current: Account { account }

    /// Replace the saved addresses (1.8 auto-add, or Remove in Settings) and save.
    public func updateServer(_ server: ServerConfig) {
        guard server != account.server else { return }
        account.server = server
        persist(account)
    }

    /// 1.9: change the latest saved config in place (no read-then-write race
    /// with another change), saving unless `save` is false (a sign-in check
    /// must not write anything). Returns the result.
    @discardableResult
    public func modifyServer(save: Bool = true, _ change: (inout ServerConfig) -> Void) -> ServerConfig {
        var server = account.server
        change(&server)
        guard server != account.server else { return server }
        account.server = server
        if save { persist(account) }
        return server
    }

    /// 1.9 Settings → Access token → Replace (already validated). The addresses
    /// stay exactly as they are; the pinned user follows the new token.
    public func replaceLongLivedToken(_ token: String, userID: String?) {
        account.credentials = .longLived(token)
        if let userID { account.server.pinned?.userID = userID }
        persist(account)
    }

    public func accessToken(base: URL) async throws -> String {
        switch account.credentials {
        case .demo: return "demo"
        case .longLived(let token): return token
        case .oauth(let tokens):
            guard tokens.needsRefresh(now: now()) else { return tokens.accessToken }
            return try await refresh(tokens, base: base).accessToken
        }
    }

    /// Force a refresh (after the server rejected the access token).
    public func invalidate(base: URL) async throws {
        if case .oauth(let tokens) = account.credentials { _ = try await refresh(tokens, base: base) }
    }

    private func refresh(_ tokens: TokenSet, base: URL) async throws -> TokenSet {
        if let refreshing { return try await refreshing.value }
        let session = session
        let now = now()
        let task = Task { try await HAAuth.refresh(tokens, base: base, session: session, now: now) }
        refreshing = task
        defer { refreshing = nil }
        let updated = try await task.value
        account.credentials = .oauth(updated)
        persist(account)
        return updated
    }
}
