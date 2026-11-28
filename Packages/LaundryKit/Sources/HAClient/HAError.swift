import Foundation
import LaundryAPI

public enum HAError: Error, Sendable, Equatable, LocalizedError {
    /// The server answered with `success: false`. `details` is the whole error
    /// object, so v0.2.3 extras (the current record on `conflict`) survive.
    case server(code: String, message: String, details: JSONValue?)
    case authInvalid(String)
    case notConnected
    case disconnected
    case timeout
    case badResponse(String)
    case http(status: Int, message: String)
    case noServerReachable

    public var errorDescription: String? {
        switch self {
        case .server(_, let message, _): message
        case .authInvalid(let message): "Home Assistant didn't accept the sign-in (\(message)). Sign in again."
        case .notConnected, .disconnected: "Not connected to Home Assistant."
        case .timeout: "Home Assistant didn't answer in time."
        case .badResponse(let message): "Unexpected answer from Home Assistant: \(message)"
        case .http(let status, let message): "Home Assistant answered \(status): \(message)"
        case .noServerReachable: "Can't reach Home Assistant on the home or the remote address."
        }
    }

    public var code: String? {
        if case .server(let code, _, _) = self { return code }
        return nil
    }

    public var isConflict: Bool { code == "conflict" }
    public var isUnauthorized: Bool {
        switch self {
        case .authInvalid: true
        case .server(let code, _, _): code == "unauthorized"
        case .http(let status, _): status == 401 || status == 403
        default: false
        }
    }

    /// Worth retrying later (network trouble), as opposed to a server "no".
    public var isTransient: Bool {
        switch self {
        case .notConnected, .disconnected, .timeout, .noServerReachable: true
        case .http(let status, _): status >= 500 || status == 0
        default: false
        }
    }

    /// The current record the server sent with a `conflict` error, if any.
    public var conflictRecord: JSONValue? {
        guard case .server("conflict", _, let details?) = self else { return nil }
        return details["current"] ?? details["record"] ?? details["data"]?["current"] ?? details["data"]
    }
}
