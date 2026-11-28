import Foundation
import Testing
@testable import HAClient

/// The saved sign-in must survive app updates. These are the exact bytes
/// version 1.0 writes to the Keychain; a later version that can't decode them
/// would sign everyone out on update. Never edit these strings: add a
/// migration instead.
@Suite("Stored account format")
struct StoredAccountTests {
    static let v1LongLived = #"{"credentials":{"longLived":{"_0":"LLT"}},"server":{"name":"Home","internalURL":"http:\/\/homeassistant.local:8123","externalURL":"https:\/\/ha.example.com"}}"#
    static let v1OAuth = #"{"credentials":{"oauth":{"_0":{"expiresAt":800000000,"refreshToken":"RT","accessToken":"AT","clientID":"https:\/\/thermitehash.github.io\/laundry-hub-ios\/client\/"}}},"server":{"externalURL":"https:\/\/ha.example.com","internalURL":"http:\/\/homeassistant.local:8123","name":"Home"}}"#
    /// 1.0 with only an internal URL (externalURL and name omitted).
    static let v1Minimal = #"{"credentials":{"longLived":{"_0":"LLT"}},"server":{"internalURL":"http:\/\/192.168.1.5:8123"}}"#

    @Test func longLivedTokenFromV1Decodes() throws {
        let account = try JSONDecoder().decode(Account.self, from: Data(Self.v1LongLived.utf8))
        #expect(account.credentials == .longLived("LLT"))
        #expect(account.server.internalURL?.absoluteString == "http://homeassistant.local:8123")
        #expect(account.server.externalURL?.absoluteString == "https://ha.example.com")
        #expect(account.server.name == "Home")
    }

    @Test func oauthFromV1Decodes() throws {
        let account = try JSONDecoder().decode(Account.self, from: Data(Self.v1OAuth.utf8))
        guard case .oauth(let tokens) = account.credentials else { Issue.record("not oauth"); return }
        #expect(tokens.accessToken == "AT")
        #expect(tokens.refreshToken == "RT")
        #expect(tokens.expiresAt == Date(timeIntervalSinceReferenceDate: 800_000_000))
    }

    @Test func minimalV1Decodes() throws {
        let account = try JSONDecoder().decode(Account.self, from: Data(Self.v1Minimal.utf8))
        #expect(account.credentials == .longLived("LLT"))
        #expect(account.server.externalURL == nil)
    }

    @Test func roundTripIsStable() throws {
        for json in [Self.v1LongLived, Self.v1OAuth] {
            let account = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
            let again = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(account))
            #expect(again == account)
        }
    }

    /// Overwriting keeps one readable item (update in place, no delete-then-add).
    /// Skipped where the test binary has no Keychain access (unsigned macOS runs).
    @Test func keychainOverwriteKeepsItem() throws {
        let store = KeychainStore(service: "LaundryHubTests-\(UUID().uuidString)", accessGroup: nil)
        defer { store.remove("account") }
        let first = Account(server: ServerConfig(internalURL: URL(string: "http://a.local"), externalURL: nil),
                            credentials: .longLived("one"))
        guard store.setCodable(first, for: "account") else { return }
        #expect(store.codable(Account.self, "account") == first)
        var second = first
        second.credentials = .longLived("two")
        #expect(store.setCodable(second, for: "account"))
        #expect(store.codable(Account.self, "account") == second)
    }
}
