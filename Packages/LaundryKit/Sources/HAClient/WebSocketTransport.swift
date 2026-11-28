import Foundation

/// A text websocket. Production uses `URLSessionWebSocketTask`; tests and
/// demo mode plug in `FakeHA`.
public protocol WebSocketTransport: Sendable {
    func connect() async throws
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

public typealias TransportFactory = @Sendable (URL) -> any WebSocketTransport

public final class URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    // URLSessionWebSocketTask is thread-safe; the class holds no other state.
    private let task: URLSessionWebSocketTask
    private let session: URLSession

    public init(url: URL, session: URLSession = .shared) {
        self.session = session
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 64 * 1024 * 1024  // full snapshots can be large
    }

    public static let factory: TransportFactory = { URLSessionWebSocketTransport(url: $0) }

    public func connect() async throws { task.resume() }

    public func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): return text
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default: throw HAError.badResponse("unknown websocket frame")
        }
    }

    public func close() { task.cancel(with: .normalClosure, reason: nil) }
}

/// `https://ha.local:8123` → `wss://ha.local:8123/api/websocket`.
public func websocketURL(for base: URL) -> URL {
    var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
    components.scheme = base.scheme == "https" ? "wss" : "ws"
    let path = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
    components.path = path + "/api/websocket"
    components.query = nil
    return components.url ?? base
}
