import Foundation

/// Which saved address the app is talking to. Settings builds every Server row
/// from one of these (the account's two URLs plus the live connection), so the
/// Home Assistant and Sync sections can't disagree.
public struct ServerRoute: Equatable, Sendable {
    public enum Using: String, Sendable {
        case home = "Home"
        case remote = "Remote"
    }

    /// The internal URL (home Wi-Fi), e.g. http://192.168.1.38:8123.
    public var home: URL?
    /// The external URL (Nabu Casa or your own domain).
    public var remote: URL?
    /// The URL of the open connection; nil while offline or connecting.
    public var active: URL?
    /// 1.8: the app added this address by itself ("Found automatically").
    public var homeFound = false
    public var remoteFound = false

    public init(server: ServerConfig, connected: URL?) {
        home = server.internalURL
        remote = server.externalURL
        active = connected
        homeFound = server.homeWasFound
        remoteFound = server.remoteWasFound
    }

    public init(home: URL?, remote: URL?, active: URL?) {
        self.home = home
        self.remote = remote
        self.active = active
    }

    /// Home when connected through the internal URL, Remote through the external one.
    public var using: Using? {
        guard let active else { return nil }
        if let home, Self.sameEndpoint(home, active) { return .home }
        if let remote, Self.sameEndpoint(remote, active) { return .remote }
        return nil
    }

    /// "192.168.1.38:8123" or "abcd.ui.nabu.casa": host and any explicit port,
    /// never the scheme, credentials, path or query.
    public static func display(_ url: URL?) -> String? {
        guard let url, let host = url.host(), !host.isEmpty else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// For diagnostics: scheme, host and port only, so no token or password can
    /// leak. 1.9: a public host is masked too ("https://nz78…ui.nabu.casa").
    public static func redacted(_ url: URL?) -> String {
        guard let url, let host = url.host() else { return "—" }
        let shown = isLocalHost(host) ? host : maskHost(host)
        return "\(url.scheme ?? "?")://\(shown)\(url.port.map { ":\($0)" } ?? "")"
    }

    static func sameEndpoint(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && a.host()?.lowercased() == b.host()?.lowercased()
            && effectivePort(a) == effectivePort(b)
    }

    private static func effectivePort(_ url: URL) -> Int? {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : url.scheme?.lowercased() == "http" ? 80 : nil)
    }
}
