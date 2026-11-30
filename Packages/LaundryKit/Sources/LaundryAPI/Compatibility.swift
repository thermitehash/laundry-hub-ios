import Foundation

/// What this app build can talk to, and the verdict on a server.
///
/// Servers up to v0.2.5 report only `api_version`; v0.2.6 adds `min_client`,
/// `api_versions_supported` and the optional `hello` handshake
/// (docs/server-contract-v0.2.6.md).
public enum Compatibility {
    /// App API versions this build speaks.
    public static let supportedAPIVersions = [1]
    /// Capabilities the app can't work without. Every server since v0.2.3 has them.
    public static let requiredCapabilities = [Capability.changes, Capability.ifRev]
    /// The oldest Laundry Hub this app works with.
    public static let minimumServerVersion = "0.2.3"

    public enum Verdict: Equatable, Sendable {
        case compatible
        /// The server is newer than this app understands: update the app.
        case appTooOld(serverAPIVersion: Int, serverVersion: String?, minClient: Int?)
        /// The server is too old for this app: update Laundry Hub in Home Assistant.
        case serverTooOld(serverVersion: String?, needs: String)

        public var isCompatible: Bool { self == .compatible }
    }

    /// The decision, from `api_info` and (when the server has it) `hello`.
    /// `clientBuild` nil = unknown (not an integer): the `min_client` check is skipped
    /// rather than locking the user out.
    public static func evaluate(_ info: APIInfo, hello: HelloResult? = nil, clientBuild: Int?,
                                supported: [Int] = supportedAPIVersions) -> Verdict {
        let appTooOld = Verdict.appTooOld(serverAPIVersion: info.apiVersion, serverVersion: info.integrationVersion,
                                          minClient: info.minClient ?? hello?.minClient)
        let serverTooOld = Verdict.serverTooOld(serverVersion: info.integrationVersion,
                                                needs: hello?.minServer ?? minimumServerVersion)
        if let hello {
            switch hello.reason {
            case "client_too_old": return appTooOld
            case "server_too_old": return serverTooOld
            default: if !hello.compatible { return appTooOld }
            }
        } else {
            if let minClient = info.minClient, let clientBuild, clientBuild < minClient { return appTooOld }
            if let versions = info.apiVersionsSupported, !versions.isEmpty, Set(versions).isDisjoint(with: supported) {
                return (versions.max() ?? 0) > (supported.max() ?? 0) ? appTooOld : serverTooOld
            }
            if info.apiVersionsSupported == nil, !supported.contains(info.apiVersion) {
                return info.apiVersion > (supported.max() ?? 0) ? appTooOld : serverTooOld
            }
        }
        if requiredCapabilities.contains(where: { !info.capabilities.contains($0) }) { return serverTooOld }
        return .compatible
    }

    /// The app's own build number (CFBundleVersion, a UTC timestamp like 202611290115).
    /// nil when it isn't a plain integer (test runners, odd builds).
    public static var clientBuild: Int? {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }

    /// The Laundry Hub version that adds an optional capability, for "Needs Laundry Hub …" notes.
    /// "0.3.4" ≥ "0.3.1" (numeric parts; anything unreadable counts as 0).
    public static func version(_ version: String, atLeast minimum: String) -> Bool {
        func parts(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let a = parts(version), b = parts(minimum)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    public static func versionAdding(_ capability: String) -> String {
        Capability.minimumVersion(capability) ?? (capability == Capability.outState ? "0.3" : "a newer version")
    }

    /// Error codes this app knows (docs/app-api.md plus HA's own). Anything else
    /// is from a newer server: logged, and a "Some features need an app update" banner.
    public static func isKnownErrorCode(_ code: String) -> Bool {
        if knownErrorCodes.contains(code) { return true }
        // Validation families the server reports per command.
        return code.hasPrefix("invalid_") || code.hasPrefix("unknown_") || code.hasPrefix("photo_")
            || code.hasSuffix("_not_found") || code.hasPrefix("not_")
    }

    static let knownErrorCodes: Set<String> = [
        "unauthorized", "conflict", "not_loaded", "unknown_garment", "invalid_format", "no_owner_mapping",
        "owner_not_allowed", "tag_not_yours", "tag_not_enrolled", "invalid_action", "unknown_photo",
        "invalid_owner", "photo_invalid", "photo_too_large", "photo_type", "failed", "not_found",
        "unknown_command", "unknown_error", "home_assistant_error", "timeout", "unavailable", "not_allowed",
        "client_too_old", "server_too_old", "quantity_too_low", "cannot_split", "cannot_merge",
        "untagged_location", "garment_has_tag", "tag_in_use", "unknown_wear", "tag_not_yours", "no_owner_mapping",
        // v0.3.0–v0.3.4
        "link_busy", "not_out", "unknown_outfit", "unknown_tryon", "ai_not_configured", "import_needs_screenshot",
        "no_link", "import_nothing", "garment_required", "wardrobe_disabled",
        // v0.3.7–v0.3.9
        "load_running", "empty_bin", "no_load", "cant_pause", "owner_needed",
        "nothing_to_set", "invalid_role_entity", "remote_start_admin",
    ]
}

/// `laundry_hub/hello` answer (v0.2.6).
public struct HelloResult: Codable, Sendable, Hashable {
    public var compatible: Bool
    /// `client_too_old`, `server_too_old` or null.
    public var reason: String?
    public var apiVersion: Int?
    public var minClient: Int?
    /// The oldest Laundry Hub this client needs, when the server knows it.
    public var minServer: String?

    public init(compatible: Bool, reason: String? = nil, apiVersion: Int? = nil, minClient: Int? = nil,
                minServer: String? = nil) {
        self.compatible = compatible
        self.reason = reason
        self.apiVersion = apiVersion
        self.minClient = minClient
        self.minServer = minServer
    }

    enum CodingKeys: String, CodingKey {
        case compatible, reason, apiVersion = "api_version", minClient = "min_client", minServer = "min_server"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        compatible = c.lenient(.compatible, true)
        reason = c.optional(.reason)
        apiVersion = c.optional(.apiVersion)
        minClient = c.optional(.minClient)
        minServer = c.optional(.minServer)
    }
}
