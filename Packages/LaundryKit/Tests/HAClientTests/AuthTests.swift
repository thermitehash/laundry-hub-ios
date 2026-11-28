import FakeHA
import Foundation
import Testing
@testable import HAClient

@Suite("OAuth and tokens", .serialized)
struct AuthTests {
    let base = URL(string: "http://ha.local:8123")!

    @Test func authorizeURLDeclaresClientAndRedirect() throws {
        let url = HAAuth.authorizeURL(base: base, state: "s1")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.path == "/auth/authorize")
        #expect(items.first { $0.name == "client_id" }?.value == "https://thermitehash.github.io/laundry-hub-ios/client/")
        #expect(items.first { $0.name == "redirect_uri" }?.value == "laundryhub://auth")
        #expect(items.first { $0.name == "response_type" }?.value == "code")
    }

    @Test func callbackChecksState() throws {
        let ok = URL(string: "laundryhub://auth?code=abc&state=s1")!
        #expect(try HAAuth.code(from: ok, expectedState: "s1") == "abc")
        #expect(throws: HAError.self) { try HAAuth.code(from: ok, expectedState: "other") }
        #expect(throws: HAError.self) { try HAAuth.code(from: URL(string: "laundryhub://auth?error=access_denied&state=s1")!, expectedState: "s1") }
    }

    @Test func exchangeAndRefresh() async throws {
        let server = FakeHAServer()
        await server.registerCode("code-1", token: "admin-token")
        let session = FakeHAURLProtocol.session(for: server)
        let now = Date(timeIntervalSince1970: 1_000)
        let tokens = try await HAAuth.exchange(code: "code-1", base: base, session: session, now: now)
        #expect(tokens.accessToken == "admin-token")
        #expect(tokens.refreshToken == "refresh-admin-token")
        #expect(tokens.expiresAt == now.addingTimeInterval(1800))
        #expect(!tokens.needsRefresh(now: now))
        #expect(tokens.needsRefresh(now: now.addingTimeInterval(1750)))

        let refreshed = try await HAAuth.refresh(tokens, base: base, session: session, now: now.addingTimeInterval(2000))
        #expect(refreshed.refreshToken == tokens.refreshToken)
        #expect(refreshed.expiresAt == now.addingTimeInterval(3800))

        await #expect(throws: HAError.self) { try await HAAuth.exchange(code: "used-or-wrong", base: base, session: session) }
    }

    @Test func providerRefreshesOnceForConcurrentCallers() async throws {
        let server = FakeHAServer()
        await server.registerCode("c", token: "admin-token")
        let session = FakeHAURLProtocol.session(for: server)
        let expired = try await HAAuth.exchange(code: "c", base: base, session: session, now: .distantPast)
        let persisted = Persisted()
        let provider = TokenProvider(account: Account(server: ServerConfig(internalURL: base, externalURL: nil), credentials: .oauth(expired)),
                                     session: session, persist: { persisted.add($0) })
        async let a = provider.accessToken(base: base)
        async let b = provider.accessToken(base: base)
        #expect(try await [a, b] == ["admin-token", "admin-token"])
        #expect(persisted.count == 1)
        guard case .oauth(let fresh) = await provider.current.credentials else { Issue.record("not oauth"); return }
        #expect(!fresh.needsRefresh())
    }

    @Test func longLivedTokenIsUsedAsIs() async throws {
        let provider = TokenProvider(account: Account(server: ServerConfig(internalURL: base, externalURL: nil), credentials: .longLived("llat")),
                                     persist: { _ in })
        #expect(try await provider.accessToken(base: base) == "llat")
    }
}

final class Persisted: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Account] = []
    func add(_ account: Account) { lock.withLock { items.append(account) } }
    var count: Int { lock.withLock { items.count } }
}
