import Foundation
import Network

/// A Home Assistant found with Bonjour (`_home-assistant._tcp`). HA puts its
/// URLs in the TXT record.
public struct DiscoveredServer: Sendable, Hashable, Identifiable {
    public var name: String
    public var internalURL: URL?
    public var externalURL: URL?
    public var version: String?
    public var id: String { internalURL?.absoluteString ?? name }

    public init(name: String, internalURL: URL?, externalURL: URL?, version: String?) {
        self.name = name
        self.internalURL = internalURL
        self.externalURL = externalURL
        self.version = version
    }

    public init?(name: String, txt: [String: String]) {
        let base = txt["internal_url"].flatMap(URL.init(string:)) ?? txt["base_url"].flatMap(URL.init(string:))
        guard base != nil || txt["external_url"] != nil else { return nil }
        self.init(
            name: txt["location_name"] ?? name,
            internalURL: base,
            externalURL: txt["external_url"].flatMap { $0.isEmpty ? nil : URL(string: $0) },
            version: txt["version"]
        )
    }

    public var config: ServerConfig { ServerConfig(internalURL: internalURL, externalURL: externalURL, name: name) }
}

/// Browses the local network for Home Assistant. Needs
/// `NSLocalNetworkUsageDescription` and `NSBonjourServices` in Info.plist.
public final class ServerBrowser: @unchecked Sendable {
    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "laundryhub.bonjour")

    public init() {}

    public func servers() -> AsyncStream<[DiscoveredServer]> {
        AsyncStream { continuation in
            let parameters = NWParameters()
            parameters.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_home-assistant._tcp", domain: nil),
                                    using: parameters)
            browser.browseResultsChangedHandler = { results, _ in
                let found = results.compactMap { result -> DiscoveredServer? in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    if case .bonjour(let record) = result.metadata {
                        return DiscoveredServer(name: name, txt: record.dictionary)
                    }
                    return nil
                }
                continuation.yield(Array(Set(found)).sorted { $0.name < $1.name })
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state { continuation.finish() }
            }
            continuation.onTermination = { _ in browser.cancel() }
            self.browser = browser
            browser.start(queue: queue)
        }
    }

    public func stop() { browser?.cancel() }
}

/// Picks the internal URL when it answers quickly (home Wi-Fi), otherwise the
/// external one. SSID checks need the location permission and an extra
/// entitlement, so reachability decides instead (DECISIONS.md).
public struct EndpointSelector: Sendable {
    /// Answers "does Home Assistant respond at this base URL within the timeout?"
    public typealias Probe = @Sendable (_ base: URL, _ timeout: TimeInterval) async -> Bool

    public var session: URLSession
    public var internalTimeout: TimeInterval
    private let probe: Probe?

    /// `probe` replaces the HTTP check (tests and the demo's simulated networks).
    public init(session: URLSession = .shared, internalTimeout: TimeInterval = 3, probe: Probe? = nil) {
        self.session = session
        self.internalTimeout = internalTimeout
        self.probe = probe
    }

    public func choose(_ server: ServerConfig) async -> URL? {
        let candidates = server.candidates
        guard candidates.count > 1 else { return candidates.first }
        for (index, url) in candidates.enumerated() {
            let timeout = index == 0 ? internalTimeout : 10
            if await reachable(url, timeout: timeout) { return url }
        }
        return nil
    }

    /// After a network change: the home URL if it answers now, else the remote one
    /// (not probed: the reconnect finds out). Nil when there's only one address.
    public func preferred(_ server: ServerConfig) async -> URL? {
        guard let home = server.internalURL, let remote = server.externalURL else { return nil }
        return await reachable(home, timeout: internalTimeout) ? home : remote
    }

    /// Any HTTP answer from `/manifest.json` (served without auth) counts.
    public func reachable(_ base: URL, timeout: TimeInterval) async -> Bool {
        if let probe { return await probe(base, timeout) }
        var request = URLRequest(url: base.appending(path: "manifest.json"))
        request.timeoutInterval = timeout
        request.httpMethod = "GET"
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse) != nil
    }
}
