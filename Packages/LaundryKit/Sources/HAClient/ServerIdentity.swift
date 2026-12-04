import Foundation
import LaundryAPI

/// 1.9: which Home Assistant the account belongs to. Pinned on the first
/// successful connect and compared on every connect through either address,
/// so Home and Remote can never feed the cache from two different servers
/// (DECISIONS.md, 1.9 (12)).
public struct ServerIdentity: Codable, Sendable, Hashable {
    /// `get_config` → `location_name`.
    public var locationName: String?
    /// `get_config` → `version` (Home Assistant Core).
    public var version: String?
    /// `auth/current_user` → `id`. Random per instance, stable across updates.
    public var userID: String?
    /// HA's instance uuid, when a Bonjour record proved it (1.8's finder).
    public var instanceID: String?

    public init(locationName: String?, version: String?, userID: String?, instanceID: String? = nil) {
        self.locationName = locationName
        self.version = version
        self.userID = userID
        self.instanceID = instanceID
    }

    public enum Verdict: Sendable, Equatable {
        case same
        /// Same instance, newer (or older) Home Assistant: the pin follows.
        case upgraded
        /// Another Home Assistant. The string says which field differs (diagnostics).
        case different(String)

        public var isDifferent: Bool { if case .different = self { true } else { false } }
    }

    /// Compares what a server says now with a reference identity.
    /// - `strict`: the reference was read just now too (Settings' Add/Edit check),
    ///   so the version must be identical.
    /// - Otherwise a version change counts as an update only when the HA user id
    ///   (random per instance) is the same; else it's another server.
    /// - `ignoringUser`: a replacement token may belong to another user of the same server.
    public func compare(to reference: ServerIdentity, strict: Bool = false, ignoringUser: Bool = false) -> Verdict {
        if !ignoringUser, let mine = userID, let theirs = reference.userID, mine != theirs { return .different("user id") }
        if let mine = instanceID.nonEmpty, let theirs = reference.instanceID.nonEmpty, mine != theirs {
            return .different("instance id")
        }
        if let mine = locationName, let theirs = reference.locationName, mine != theirs { return .different("location name") }
        if let mine = version, let theirs = reference.version, mine != theirs {
            if strict || ignoringUser { return .different("version") }
            guard let mineUser = userID, mineUser == reference.userID else { return .different("version") }
            return .upgraded
        }
        return .same
    }

    /// Reads the identity over an authenticated connection.
    static func read(_ connection: HAConnection) async throws -> (ServerIdentity, HAConfigInfo) {
        let json = try await connection.send("get_config", timeout: .seconds(10))
        let user = try await connection.send("auth/current_user", timeout: .seconds(10))
        let config = HAConfigInfo(json)
        return (ServerIdentity(locationName: config.locationName, version: config.version,
                               userID: user["id"]?.stringValue), config)
    }
}

extension Optional where Wrapped == String {
    /// Nil for nil or "" (1.9 writes an empty instance id when nothing was proven).
    var nonEmpty: String? { self.flatMap { $0.isEmpty ? nil : $0 } }
}

/// Settings → Home Assistant: an address that points at another Home Assistant
/// (or rejected the sign-in), and a Home address seen on this network.
public struct AddressStatus: Sendable, Equatable {
    /// Addresses the app refuses to use until they're edited (or the next launch).
    public var mismatched: Set<ServerRoute.Using>
    /// 1.9: "Found 192.168.1.38:8123 on your network. Use as Home?"
    public var homeSuggestion: URL?

    public init(mismatched: Set<ServerRoute.Using> = [], homeSuggestion: URL? = nil) {
        self.mismatched = mismatched
        self.homeSuggestion = homeSuggestion
    }
}

/// Why Settings didn't save an address or a token. Nothing changes on any of these.
public enum AddressCheckError: Error, Sendable, Equatable, LocalizedError {
    case invalid
    case duplicate(ServerRoute.Using)
    case bothEmpty
    case unreachable(String?)
    case rejected
    case differentServer(name: String?, version: String?)
    case noReference
    case notLongLived
    case emptyToken

    public var errorDescription: String? {
        switch self {
        case .invalid:
            "That isn't an address Laundry Hub can use. Enter something like 192.168.1.38:8123 or https://example.ui.nabu.casa."
        case .duplicate(let other):
            "That's already your \(other.rawValue) address."
        case .bothEmpty:
            "Keep at least one address. Edit it instead, or sign out."
        case .unreachable(let host):
            "Couldn't reach Home Assistant\(host.map { " at \($0)" } ?? ""). Check the address, and that this iPhone is on a network that can reach it. Nothing was changed."
        case .rejected:
            "That Home Assistant didn't accept your sign-in, so it's probably a different Home Assistant. Nothing was changed."
        case .differentServer(let name, let version):
            "That's a different Home Assistant\(name.map { " (\($0)\(version.map { ", \($0)" } ?? ""))" } ?? ""). Nothing was changed."
        case .noReference:
            "Connect to Home Assistant once first, then try again."
        case .notLongLived:
            "This account signed in with Home Assistant, so there's no token to replace."
        case .emptyToken:
            "Paste a long-lived access token first."
        }
    }
}

// MARK: Masking (1.9)

extension ServerRoute {
    /// Settings, Sync and diagnostics never show the Remote address in full:
    /// "nz78…ui.nabu.casa". Local addresses (private IPs, .local, single-label
    /// names) are shown as they are.
    public static func masked(_ url: URL?) -> String? {
        guard let url, let host = url.host(), !host.isEmpty else { return nil }
        if isLocalHost(host) { return display(url) }
        return maskHost(host)
    }

    /// The text for an address in the slot it's saved in: Home in full, Remote masked.
    public static func label(_ url: URL?, slot: Using?) -> String? {
        slot == .home ? display(url) : masked(url)
    }

    static func maskHost(_ host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        if labels.count == 4, labels.allSatisfy({ Int($0) != nil }) { return "\(labels[0])…" }  // a public IPv4
        if host.contains(":") { return "\(host.prefix(4))…" }  // IPv6
        let first = labels.first ?? host
        let shown = first.count > 4 ? String(first.prefix(4)) : String(first.prefix(max(1, first.count / 2)))
        guard labels.count > 1 else { return "\(shown)…" }
        return "\(shown)…\(labels.dropFirst().joined(separator: "."))"
    }

    /// Private and link-local IPs, `.local`, `localhost` and single-label names.
    public static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".local") || host == "localhost" || !host.contains(".") && !host.contains(":") { return true }
        if host.contains(":") { return host.hasPrefix("fe80") || host.hasPrefix("fd") || host.hasPrefix("fc") }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    /// "••••••abcd": the last four characters only.
    public static func maskToken(_ token: String) -> String {
        token.count >= 12 ? "••••••\(token.suffix(4))" : "••••••"
    }
}
