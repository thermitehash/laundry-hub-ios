import Foundation
import LaundryAPI

/// The parts of Home Assistant's `get_config` the address finder reads.
public struct HAConfigInfo: Sendable, Equatable {
    public var internalURL: URL?
    public var externalURL: URL?
    public var locationName: String?
    public var version: String?

    public init(internalURL: URL?, externalURL: URL?, locationName: String?, version: String?) {
        self.internalURL = internalURL
        self.externalURL = externalURL
        self.locationName = locationName
        self.version = version
    }

    public init(_ json: JSONValue) {
        func url(_ key: String) -> URL? {
            json[key]?.stringValue.flatMap { $0.isEmpty ? nil : ServerConfig.normalize($0) }
        }
        self.init(internalURL: url("internal_url"), externalURL: url("external_url"),
                  locationName: json["location_name"]?.stringValue, version: json["version"]?.stringValue)
    }
}

/// 1.8: fills a missing Home or Remote address by itself (DECISIONS.md).
///
/// The address comes from the signed-in server's own `get_config` (read over the
/// connection that's already authenticated); Bonjour on home Wi-Fi is the
/// fallback. Either way it is saved only when a Bonjour record proves it belongs
/// to the same Home Assistant instance:
/// - the record carries a `uuid` (HA's instance id),
/// - it announces the address the account already uses (its Remote, or its Home),
///   with the same location name and version as the signed-in server,
/// - it announces the candidate address too, and no other instance claims it.
/// That uuid is pinned in the account, and a found Home address is checked
/// against it again before every use (`EndpointSelector`), so the token never
/// goes to another server. A typed address is never replaced.
public enum AddressFinder {
    /// Worth a `get_config` + Bonjour look: an address is missing and wasn't removed.
    public static func needsLookup(_ server: ServerConfig) -> Bool {
        (server.internalURL == nil && server.found?.removedHome != true)
            || (server.externalURL == nil && server.found?.removedRemote != true)
    }

    /// The account's server with any missing address filled in, or nil when
    /// nothing can be added safely.
    public static func propose(server: ServerConfig, config: HAConfigInfo,
                               nearby: [DiscoveredServer]) -> ServerConfig? {
        let found = server.found
        let needHome = server.internalURL == nil && found?.removedHome != true
        let needRemote = server.externalURL == nil && found?.removedRemote != true
        guard needHome || needRemote, let record = identity(server: server, config: config, nearby: nearby),
              let instanceID = record.uuid else { return nil }

        var updated = server
        var marks = found ?? FoundAddresses(instanceID: instanceID)
        marks.instanceID = instanceID
        if needHome, let home = agreed(config.internalURL, record.internalURL),
           !claimedByOther(home, instanceID: instanceID, nearby: nearby),
           server.externalURL.map({ !ServerRoute.sameEndpoint($0, home) }) ?? true {
            updated.internalURL = home
            marks.home = true
        }
        if needRemote, let remote = agreed(config.externalURL, record.externalURL),
           remote.scheme?.lowercased() == "https",
           server.internalURL.map({ !ServerRoute.sameEndpoint($0, remote) }) ?? true {
            updated.externalURL = remote
            marks.remote = true
        }
        guard updated.internalURL != server.internalURL || updated.externalURL != server.externalURL else { return nil }
        updated.found = marks
        return updated
    }

    /// The one Bonjour record that is the signed-in instance, or nil when none
    /// (or more than one) qualifies.
    static func identity(server: ServerConfig, config: HAConfigInfo, nearby: [DiscoveredServer]) -> DiscoveredServer? {
        let matches = nearby.filter { record in
            guard let uuid = record.uuid else { return false }
            if let pinned = server.found?.instanceID, pinned != uuid { return false }
            let sharesAddress = server.externalURL.map { ours in record.externalURL.map { ServerRoute.sameEndpoint($0, ours) } ?? false } == true
                || server.internalURL.map { ours in record.internalURL.map { ServerRoute.sameEndpoint($0, ours) } ?? false } == true
            guard sharesAddress else { return false }
            if let version = config.version, let theirs = record.version, version != theirs { return false }
            if let location = config.locationName, location != record.name { return false }
            return true
        }
        let ids = Set(matches.compactMap(\.uuid))
        return ids.count == 1 ? matches.first : nil
    }

    /// `get_config`'s address when Bonjour announces the same one; Bonjour's when
    /// `get_config` has none (the fallback). Nil when they disagree.
    static func agreed(_ fromConfig: URL?, _ fromBonjour: URL?) -> URL? {
        guard let fromBonjour else { return nil }
        guard let fromConfig else { return fromBonjour }
        return ServerRoute.sameEndpoint(fromConfig, fromBonjour) ? fromConfig : nil
    }

    static func claimedByOther(_ url: URL, instanceID: String, nearby: [DiscoveredServer]) -> Bool {
        nearby.contains { record in
            record.uuid != instanceID && record.internalURL.map { ServerRoute.sameEndpoint($0, url) } == true
        }
    }

    /// Before a found Home address is used: an instance with the pinned uuid
    /// announces it on this network.
    public static func verifies(_ url: URL, instanceID: String, nearby: [DiscoveredServer]) -> Bool {
        nearby.contains { record in
            record.uuid == instanceID && record.internalURL.map { ServerRoute.sameEndpoint($0, url) } == true
        } && !claimedByOther(url, instanceID: instanceID, nearby: nearby)
    }

    /// Settings → Remove: forget a found address and don't add it back.
    public static func remove(_ which: ServerRoute.Using, from server: ServerConfig) -> ServerConfig {
        var updated = server
        guard var marks = server.found else { return server }
        switch which {
        case .home:
            guard server.homeWasFound else { return server }
            updated.internalURL = nil
            marks.home = false
            marks.removedHome = true
        case .remote:
            guard server.remoteWasFound else { return server }
            updated.externalURL = nil
            marks.remote = false
            marks.removedRemote = true
        }
        updated.found = marks
        return updated
    }
}
