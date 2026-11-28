import Foundation
import HAClient
import LaundryAPI
import Observation

/// Why the app won't use this server.
public enum ServerCheckError: Error, Equatable, LocalizedError {
    case notInstalled
    case unsupportedVersion(Int)
    case accessDenied

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "Laundry Hub isn't installed on this Home Assistant, or it's older than 0.2.3. Install or update it with HACS, then try again."
        case .unsupportedVersion(let version):
            version > supportedAPIVersions.upperBound
                ? "This Home Assistant runs a newer Laundry Hub (API \(version)). Update the app."
                : "This Laundry Hub is too old for the app (API \(version)). Update Laundry Hub to 0.2.3 or later."
        case .accessDenied:
            "Your Home Assistant user can't use Laundry Hub. Ask an admin to set Configure → App access to Household and choose your person."
        }
    }
}

/// What the scan sheet shows after a tag is read.
public struct TapOutcome: Sendable, Hashable {
    public var uid: String
    public var garment: Garment?
    public var actions: [TapAction]
    /// The answer came from the cache because Home Assistant was unreachable.
    public var offline: Bool

    public var isKnown: Bool { garment != nil }
}

/// Keeps the cache in sync with Home Assistant: `changes` on connect, live
/// events from `subscribe`, and the outbox sent strictly in order.
@MainActor
@Observable
public final class SyncEngine {
    public let store: LaundryStore
    @ObservationIgnored public let client: LaundryClient
    public private(set) var connection: ConnectionState = .offline
    public private(set) var isSyncing = false
    /// The live `subscribe` stream is open.
    public private(set) var isListening = false
    public private(set) var lastError: String?
    /// Shown as `phone:<deviceName>` in recent taps.
    public var deviceName = "iPhone"
    /// Phone taps older than this are dropped instead of sent.
    public static let tapExpiry: TimeInterval = 10 * 60

    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var changesPending = false
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored public var photoStore: OutboxPhotoStore?

    public init(store: LaundryStore, client: LaundryClient, now: @escaping @Sendable () -> Date = { .now }) {
        self.store = store
        self.client = client
        self.now = now
    }

    public var isConnected: Bool {
        if case .connected = connection { true } else { false }
    }

    // MARK: Lifecycle

    /// Connect and stay connected; sync every time the socket comes up.
    public func start() {
        guard tasks.isEmpty else { return }
        let client = client
        tasks.append(Task { [weak self] in
            for await state in await client.states() {
                guard let self else { return }
                self.connection = state
                if case .connected = state { await self.onConnected() }
            }
        })
        Task { await client.start() }
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        Task { await client.stop() }
    }

    /// Foreground / pull-to-refresh: reconnect now if offline, otherwise sync.
    public func refresh(full: Bool = false) async {
        if isConnected {
            if full { try? await fullRead() } else { await syncChanges() }
            await flushOutbox()
        } else {
            await client.retryNow()
        }
    }

    /// Sign-in check: connect, read `api_info` and refuse unsupported servers.
    public func checkServer() async throws -> APIInfo {
        try await client.connectOnce()
        connection = await client.state
        let info: APIInfo
        do {
            info = try await client.send(.apiInfo, as: APIInfo.self)
        } catch let error as HAError {
            switch error.code {
            case "unknown_command", "not_loaded": throw ServerCheckError.notInstalled
            case "unauthorized": throw ServerCheckError.accessDenied
            default: throw error
            }
        }
        guard info.isSupported else { throw ServerCheckError.unsupportedVersion(info.apiVersion) }
        store.setAPIInfo(info)
        return info
    }

    private func onConnected() async {
        do {
            _ = try await checkServer()
        } catch let error as ServerCheckError {
            lastError = error.localizedDescription
            store.addBanner(Banner(kind: .error, message: error.localizedDescription))
            return
        } catch {
            return
        }
        // Subscribe before catching up, so nothing between the two is missed;
        // events that arrive during the sync queue another `changes` pass.
        let stream = try? await client.subscribe()
        isListening = stream != nil
        await syncChanges()
        await flushOutbox()
        if let stream { await listen(stream) }
        isListening = false
    }

    private func listen(_ stream: AsyncStream<JSONValue>) async {
        for await json in stream {
            let event = LaundryEvent(json: json)
            if let tap = event.tap { store.recordLiveTap(tap) }
            if let changes = event.changes {
                store.apply(changes, now: now())
            } else if event.changed || (event.rev ?? 0) > (store.rev ?? 0) {
                await syncChanges()
            }
        }
    }

    // MARK: Reading

    /// `changes {since_rev}`, or a full `data` read on first run or `reset`.
    public func syncChanges() async {
        if isSyncing {
            changesPending = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            changesPending = false
            do {
                if let rev = store.rev {
                    let changes = try await client.send(.changes(since: rev), as: Changes.self)
                    if changes.reset { try await fullRead() } else { store.apply(changes, now: now()) }
                } else {
                    try await fullRead()
                }
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                return
            }
        } while changesPending
    }

    public func fullRead() async throws {
        let snapshot = try await client.send(.data, as: Snapshot.self, timeout: .seconds(60))
        store.replaceAll(with: snapshot, now: now())
    }

    // MARK: Writing

    /// Queue a write (applied locally at once) and send it when connected.
    public func perform(_ command: LaundryCommand, label: String) {
        store.enqueue(command, label: label, kind: command.name == "tap" ? .tap : .write, now: now())
        Task { await flushOutbox() }
    }

    /// Send the outbox in order. Stops at the first network failure.
    public func flushOutbox() async {
        guard !flushing, isConnected else { return }
        flushing = true
        defer { flushing = false }
        var expired = 0
        while let entry = store.outbox.first {
            if entry.outboxKind == .tap, now().timeIntervalSince(entry.createdAt) > Self.tapExpiry {
                expired += 1
                store.removeOutbox(entry)
                continue
            }
            guard await send(entry) else { break }
        }
        if expired > 0 {
            store.addBanner(Banner(kind: .expiredTaps, message: expired == 1
                ? "One iPhone tap was more than 10 minutes old and wasn't sent. Tap that garment again."
                : "\(expired) iPhone taps were more than 10 minutes old and weren't sent. Tap those garments again."))
        }
    }

    /// Returns false when sending should stop (network trouble).
    private func send(_ entry: OutboxEntry) async -> Bool {
        guard var command = entry.decodedCommand else {
            store.removeOutbox(entry)
            return true
        }
        let localID = command.params["local_id"]?.stringValue
        command.params["local_id"] = nil
        if command.isBulk { command = command.withIfRevs(entry.decodedIfRevs) } else { command = command.withIfRev(entry.ifRev) }
        let garmentID = entry.garmentID
        let oldRev = garmentID.flatMap { store.garment($0)?.rev }
        do {
            let result: JSONValue
            if entry.outboxKind == .photo {
                guard let file = entry.photoFile, let data = photoStore?.data(file), let garmentID else {
                    store.removeOutbox(entry)
                    return true
                }
                result = try await client.uploadPhoto(garmentID: garmentID, jpeg: data)
                photoStore?.remove(file)
            } else {
                result = try await client.send(command)
            }
            applyResult(result, of: command)
            store.removeOutbox(entry)
            if let localID, let real = result["id"]?.stringValue {
                store.remap(localID: localID, to: real)
            }
            if let garmentID, let updated = store.garment(garmentID) {
                store.rebase(garment: garmentID, from: oldRev, to: updated.rev)
            }
            return true
        } catch let error as HAError where error.isConflict {
            // The server's version wins; offer to re-apply ours on top of it.
            applyConflictRecord(error)
            store.removeOutbox(entry)
            let banner = Banner(kind: .conflict(command: command.withIfRev(nil), kind: entry.outboxKind),
                                message: "Changed on Home Assistant — \(entry.label) wasn't applied")
            store.addBanner(banner)
            return true
        } catch let error as HAError where error.isTransient {
            entry.attempts += 1
            store.saveOutbox()
            return false
        } catch {
            store.removeOutbox(entry)
            if entry.outboxKind == .photo, let file = entry.photoFile { photoStore?.remove(file) }
            store.addBanner(Banner(kind: .error, message: "\(entry.label.prefix(1).uppercased() + entry.label.dropFirst()) wasn't saved: \(error.localizedDescription)"))
            return true
        }
    }

    /// Re-apply a conflicted edit against the server's current version.
    public func reapply(_ banner: Banner) {
        guard case .conflict(let command, let kind) = banner.kind else { return }
        store.dismissBanner(banner.id)
        store.enqueue(command, label: banner.message.components(separatedBy: "— ").last?
            .replacingOccurrences(of: " wasn't applied", with: "") ?? "your edit", kind: kind, now: now())
        Task { await flushOutbox() }
    }

    private func applyConflictRecord(_ error: HAError) {
        guard let current = error.conflictRecord else { return }
        let kind: String? = if case .server(_, _, let details) = error { details?["kind"]?.stringValue } else { nil }
        if kind == "purchase", let card = try? current.decode(PurchaseCard.self) {
            store.upsert(card)
        } else if let garment = try? current.decode(Garment.self) {
            store.upsert(garment)
        }
    }

    private func applyResult(_ result: JSONValue, of command: LaundryCommand) {
        if command.name == "garment/delete", let id = command.garmentID ?? result["garment_id"]?.stringValue {
            store.removeGarment(id)
            return
        }
        if let garmentJSON = result["garment"], let garment = try? garmentJSON.decode(Garment.self) {
            store.upsert(garment)  // tap
        } else if result["uids"] != nil, let garment = try? result.decode(Garment.self) {
            store.upsert(garment)  // garment view
        } else if result["store_key"] != nil || result["status"] != nil, let card = try? result.decode(PurchaseCard.self) {
            store.upsert(card)
        }
        // Bulk results ({moved}, {updated}) arrive through `changes`.
        if command.isBulk || command.name.hasPrefix("purchases/") || command.name == "unknown/dismiss" {
            Task { await syncChanges() }
        }
    }

    // MARK: Online-only calls

    /// A direct request (AI describe, URL import preview, suggestions…).
    public func call(_ command: LaundryCommand, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        guard isConnected else { throw HAError.notConnected }
        let result = try await client.send(command, timeout: timeout)
        applyResult(result, of: command)
        return result
    }

    // MARK: Phone taps

    /// A tag read with the iPhone. Online: `tap {uid}` so the server records it
    /// (unknown tags appear in Add everywhere). Offline: answered from the cache.
    public func tap(uid: String) async -> TapOutcome {
        if isConnected {
            do {
                let result = try await client.send(.tap(uid: uid, deviceName: deviceName), as: TapResult.self)
                if let garment = result.garment { store.upsert(garment) }
                return TapOutcome(uid: uid, garment: result.garment, actions: result.availableActions, offline: false)
            } catch let error as HAError where !error.isTransient {
                store.addBanner(Banner(kind: .error, message: error.localizedDescription))
            } catch {}
        }
        let garment = store.garment(uid: uid)
        return TapOutcome(uid: uid, garment: garment, actions: garment.map(Self.localActions) ?? [], offline: true)
    }

    /// Apply one of `available_actions` (queued, expires after 10 minutes).
    public func applyTap(uid: String, action: TapAction) {
        let name = store.garment(uid: uid)?.name ?? "that garment"
        perform(.tap(uid: uid, deviceName: deviceName, action: action.id), label: "your tap of \(name)")
    }

    /// The actions the server offers (app-api.md), for offline use.
    public static func localActions(_ garment: Garment) -> [TapAction] {
        var actions = Station.closets.map { TapAction(id: "put_away:\($0)") }
        actions.append(TapAction(id: "in_wash:\(garment.washBin)"))
        actions.append(TapAction(id: "drying:\(garment.dryType)"))
        return actions
    }

    // MARK: Background refresh

    /// BGAppRefreshTask: catch up once and return.
    public func backgroundRefresh() async -> Bool {
        do {
            try await client.connectOnce()
            connection = await client.state
            await syncChanges()
            await flushOutbox()
            return lastError == nil
        } catch {
            return false
        }
    }
}
