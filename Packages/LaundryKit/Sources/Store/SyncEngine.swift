import Foundation
import HAClient
import LaundryAPI
import Observation

/// Why the app won't use this server.
public enum ServerCheckError: Error, Equatable, LocalizedError {
    case notInstalled
    case incompatible(Compatibility.Verdict)
    case accessDenied

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "Laundry Hub isn't installed on this Home Assistant, or it's older than 0.2.3. Install or update it with HACS, then try again."
        case .incompatible(.appTooOld):
            "Your Home Assistant has a newer Laundry Hub that this app version can't use. Update the app to continue."
        case .incompatible(.serverTooOld(_, let needs)):
            "This app needs Laundry Hub \(needs) or newer. Update it in Home Assistant → Settings → Marketplace (HACS)."
        case .incompatible(.compatible):
            nil
        case .accessDenied:
            "Your Home Assistant user can't use Laundry Hub. Ask an admin to set Configure → App access to Household and choose your person."
        }
    }
}

/// How to undo a "Wore it".
public enum WearReceipt: Sendable, Hashable {
    case server(garmentID: String, wearID: String)
    case queued(garmentID: String, seq: Int)
}

/// What the scan sheet shows after a tag is read.
public struct TapOutcome: Sendable, Hashable {
    public var uid: String
    public var garment: Garment?
    public var actions: [TapAction]
    /// The answer came from the cache because Home Assistant was unreachable.
    public var offline: Bool
    /// v0.2.8: this tap attached the tag to a garment waiting for one.
    public var linked = false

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
    /// When the last read from Home Assistant finished (Settings → Sync).
    public private(set) var lastErrorAt: Date?
    /// The verdict on this server. Anything but `.compatible` stops all reads
    /// and writes and shows the update screen; the cache is kept.
    public private(set) var compatibility: Compatibility.Verdict = .compatible
    /// The HA user this session runs as.
    public private(set) var user: HAUser?
    /// The app is in the background: the socket is closed on purpose.
    public private(set) var isSuspended = false
    /// Bumps after each connect's first sync, so a background refresh can wait for it.
    public private(set) var syncedConnections = 0
    /// Called after the cache was wiped for another account (the app clears photo caches).
    @ObservationIgnored public var onWipe: (@MainActor () async -> Void)?
    /// v0.3.7: a phone tap into another bin answered a garment's suggested care
    /// (the app says so, with Undo).
    /// 0.3.11: the tap's `event_id` (for `care/undo_learned`), when the server sent one.
    @ObservationIgnored public var onCareAnswer: (@MainActor (Garment, String?) -> Void)?
    /// A queued write was refused or conflicted, and its local change was dropped
    /// (the app takes down a success toast it showed when the write was queued).
    @ObservationIgnored public var onWriteFailed: (@MainActor (String) -> Void)?
    /// This build's number, for `hello` and `min_client` (tests override it).
    @ObservationIgnored public var clientBuild: Int? = Compatibility.clientBuild
    @ObservationIgnored private var warnedAboutUpdate = false
    /// Wears sent from the outbox: entry seq → the server's wear id (for Undo).
    @ObservationIgnored private var sentWears: [Int: String] = [:]
    /// Shown as `phone:<deviceName>` in recent taps.
    public var deviceName = "iPhone"
    /// Phone taps older than this are dropped instead of sent.
    public static let tapExpiry: TimeInterval = 10 * 60

    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var changesPending = false
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored public var photoStore: OutboxPhotoStore?
    // v0.3 feeds (suggestions, stats, try-ons, settings, drafts): not in `changes`.
    @ObservationIgnored var feedsTask: Task<Void, Never>?
    @ObservationIgnored var loadTask: Task<Void, Never>?
    @ObservationIgnored var cleanTask: Task<Void, Never>?
    @ObservationIgnored var lastCleanIDs: Set<String>?
    @ObservationIgnored var lastFeedsAt: Date?
    @ObservationIgnored var lastFullReadAt: Date?
    /// How often a connect re-reads the whole snapshot when the server has v0.3
    /// feeds (the morning suggestion arrives this way).
    public static let feedsFullReadInterval: TimeInterval = 3 * 3600

    /// The client stop that `stop()` started; `start()` waits for it.
    private var clientStopping: Task<Void, Never>?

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
        isSuspended = false
        // A stop() just before must finish first: two bare Tasks could run in
        // either order and leave the client stopped (seen under load in tests).
        let stopping = clientStopping
        Task {
            await stopping?.value
            await client.start()
        }
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        // The state listener is gone, so record the end state here.
        connection = .offline
        isListening = false
        let client = client
        clientStopping = Task { await client.stop() }
    }

    /// App went to the background: close the socket cleanly instead of
    /// leaving one the system will kill while we're suspended.
    public func suspend() async {
        guard !isSuspended else { return }
        isSuspended = true
        diag("lifecycle", "suspend: closing the socket")
        await client.stop()
        connection = .offline
    }

    /// App is active again: always a fresh socket (the old one may be dead
    /// without our knowing), then the usual connect → check → sync.
    public func resume() async {
        isSuspended = false
        diag("lifecycle", "resume: reconnecting")
        await client.reconnect()
    }

    /// Foreground / pull-to-refresh: reconnect now if offline, otherwise sync.
    public func refresh(full: Bool = false) async {
        if isConnected {
            guard compatibility.isCompatible else { return await recheck() }
            if full { try? await fullRead() } else { await syncChanges() }
            await flushOutbox()
        } else {
            await client.retryNow()
        }
    }

    /// The update screen's Retry: a fresh connection runs every check again.
    public func recheck() async {
        diag("compat", "retry")
        await client.reconnect()
    }

    /// Sign-in check: connect, read `api_info` (and `hello`) and refuse servers this build can't use.
    public func checkServer() async throws -> APIInfo {
        try await client.connectOnce()
        connection = await client.state
        let (info, verdict) = try await evaluateServer()
        guard verdict.isCompatible else { throw ServerCheckError.incompatible(verdict) }
        return info
    }

    /// `api_info`, then `hello` when the server lists it, then the verdict.
    private func evaluateServer() async throws -> (APIInfo, Compatibility.Verdict) {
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
        var hello: HelloResult?
        if info.hasHello {
            do {
                hello = try await client.send(.hello(apiVersions: Compatibility.supportedAPIVersions, build: clientBuild),
                                              as: HelloResult.self)
            } catch {
                diag("compat", "hello failed, using api_info: \(error.localizedDescription)", level: .warning)
            }
        }
        let verdict = Compatibility.evaluate(info, hello: hello, clientBuild: clientBuild)
        diag("compat", "server \(info.integrationVersion) api \(info.apiVersion) min_client \(info.minClient.map(String.init) ?? "-") build \(clientBuild.map(String.init) ?? "?"): \(verdict)")
        store.setAPIInfo(info)
        compatibility = verdict
        return (info, verdict)
    }

    private func onConnected() async {
        let info: APIInfo
        do {
            let (checked, verdict) = try await evaluateServer()
            guard verdict.isCompatible else { return }  // the update screen shows; no reads or writes
            info = checked
        } catch let error as ServerCheckError {
            lastError = error.localizedDescription
            lastErrorAt = now()
            store.addBanner(Banner(kind: .error, message: error.localizedDescription))
            return
        } catch {
            diag("sync", "server check failed: \(error.localizedDescription)", level: .warning)
            return
        }
        // The cache belongs to one (server, HA user). Anyone else's records go.
        let needsFullLoad = await claimCache(info)
        // Subscribe before catching up, so nothing between the two is missed;
        // events that arrive during the sync queue another `changes` pass.
        let stream = try? await client.subscribe()
        isListening = stream != nil
        if needsFullLoad || needsFeedsReload(info) {
            await read { try await self.fullRead() }
        } else if let local = store.rev, let remote = info.rev, local > remote {
            diag("sync", "stored rev \(local) is newer than the server's \(remote): treating as reset", level: .warning)
            await read { try await self.fullRead() }
        } else {
            await syncChanges()
        }
        await flushOutbox()
        syncedConnections += 1
        if let stream { await listen(stream) }
        isListening = false
    }

    /// Returns true when the cache was wiped (or empty) and needs a full `data` load.
    private func claimCache(_ info: APIInfo) async -> Bool {
        let account = await client.account
        // 1.9: frozen when the server identity is pinned, so adding or editing an
        // address keeps the cache and the outbox (the 1.0–1.8 value until then).
        let server = account.server.cacheKeyServer
        var userKey: String
        do {
            let user = try await client.currentUser()
            self.user = user
            userKey = user.id
        } catch {
            // Without a user id, fall back to role and owner (still separates accounts).
            diag("sync", "auth/current_user failed: \(error.localizedDescription)", level: .warning)
            userKey = "\(info.role.rawValue):\(info.owner ?? "-")"
        }
        let wiped = store.claim(accountKey: "\(server)|\(userKey)", userName: user?.name)
        if wiped {
            store.setAPIInfo(info)  // the wipe cleared it
            await onWipe?()
        }
        return wiped || store.rev == nil
    }

    private func listen(_ stream: AsyncStream<JSONValue>) async {
        for await json in stream {
            guard compatibility.isCompatible else { continue }
            // An HA update applied while the app is open: check again.
            if let version = json["integration_version"]?.stringValue,
               version != store.apiInfo?.integrationVersion {
                diag("compat", "integration_version changed to \(version) mid-session")
                if let verdict = try? await evaluateServer().1, !verdict.isCompatible { continue }
            }
            let event = LaundryEvent(json: json)
            if let tap = event.tap { store.recordLiveTap(tap) }
            if let changes = event.changes {
                store.apply(changes, now: now())
                scheduleCleanRefresh()
            } else if event.changed || (event.rev ?? 0) > (store.rev ?? 0) {
                await syncChanges()
            }
            // v0.3.8: the load and washer status only come with `data`.
            if event.changed { scheduleLoadRefresh() }
        }
    }

    /// Something from a newer server (unknown error code, a shape this build
    /// can't read): log it, tell the user once, carry on.
    func noteUnexpected(_ error: any Error, command: String) {
        let unexpected: Bool
        switch error as? HAError {
        case .server(let code, _, _)?: unexpected = !Compatibility.isKnownErrorCode(code)
        case .badResponse?: unexpected = true
        default: unexpected = false
        }
        guard unexpected else { return }
        diag("compat", "\(command): unexpected response: \(error.localizedDescription)", level: .warning)
        warnAboutUpdate()
    }

    /// `tally`: what this read's decode dropped (task-local, so overlapping reads
    /// don't count each other's records).
    private func checkDecodeIssues(_ context: String, _ tally: DecodeIssues.Tally) {
        let (dropped, kind) = (tally.count, tally.lastKind)
        guard dropped > 0 else { return }
        diag("compat", "\(context): skipped \(dropped) record(s) of type \(kind ?? "?") this build can't read", level: .warning)
        warnAboutUpdate()
    }

    private func warnAboutUpdate() {
        guard !warnedAboutUpdate else { return }
        warnedAboutUpdate = true
        store.addBanner(Banner(kind: .info, message: "Some features need an app update."))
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
            let ok = await read {
                if let rev = self.store.rev {
                    let (changes, tally) = try await DecodeIssues.collect {
                        try await self.client.send(.changes(since: rev), as: Changes.self)
                    }
                    if changes.reset {
                        diag("sync", "changes since \(rev): reset (server rev \(changes.rev)); reloading")
                        try await self.fullRead()
                    } else {
                        self.store.apply(changes, now: self.now())
                        self.checkDecodeIssues("changes", tally)
                        self.scheduleFeedsRefresh()
                        self.scheduleCleanRefresh()
                    }
                } else {
                    try await self.fullRead()
                }
            }
            if !ok { return }
        } while changesPending
    }

    /// Runs a read, recording the outcome for Settings → Sync.
    @discardableResult
    private func read(_ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            lastErrorAt = now()
            diag("sync", "read failed: \(error.localizedDescription)", level: .warning)
            noteUnexpected(error, command: "changes/data")
            return false
        }
    }

    /// Full `data` load: replaces every cached record (first run, reset, new account).
    public func fullRead() async throws {
        let (snapshot, tally) = try await DecodeIssues.collect {
            try await client.send(.data, as: Snapshot.self, timeout: .seconds(60))
        }
        store.replaceAll(with: snapshot, now: now())
        lastFullReadAt = now()
        lastFeedsAt = now()
        diag("sync", "full load: rev \(snapshot.rev), \(snapshot.garments.count) garments")
        checkDecodeIssues("data", tally)
        scheduleCleanRefresh(force: true)
    }

    /// Settings → Reset local data: wipe everything except the sign-in, then reload.
    public func resetLocalData() async {
        diag("sync", "reset local data (user)")
        store.wipe()
        await onWipe?()
        await client.reconnect()
    }

    // MARK: Writing

    /// Queue a write (applied locally at once) and send it when connected.
    public func perform(_ command: LaundryCommand, label: String) {
        store.enqueue(command, label: label, kind: command.name == "tap" ? .tap : .write, now: now())
        Task { await flushOutbox() }
    }

    /// Send the outbox in order. Stops at the first network failure.
    public func flushOutbox() async {
        guard !flushing, isConnected, compatibility.isCompatible else { return }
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
            if command.name == "garment/wear", let wear = try? result["wear"]?.decode(WearEntry.self) {
                sentWears[entry.seq] = wear.id
            }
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
            onWriteFailed?(entry.label)
            return true
        } catch let error as HAError where error.isTransient {
            entry.attempts += 1
            store.saveOutbox()
            return false
        } catch {
            store.removeOutbox(entry)
            if entry.outboxKind == .photo, let file = entry.photoFile { photoStore?.remove(file) }
            store.addBanner(Banner(kind: .error, message: "\(entry.label.prefix(1).uppercased() + entry.label.dropFirst()) wasn't saved: \(error.localizedDescription)"))
            noteUnexpected(error, command: command.name)
            onWriteFailed?(entry.label)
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
        applyFeedResult(result, of: command)
        if let garmentJSON = result["garment"], let garment = try? garmentJSON.decode(Garment.self) {
            store.upsert(garment)  // tap
            if command.name == "tap", let action = command.params["action"]?.stringValue, action.hasPrefix("in_wash:"),
               let undo = garment.v3.careSuggestion?.undoBin, undo != garment.washBin,
               garment.washBin == String(action.dropFirst("in_wash:".count)) {
                let eventID = result["event_id"]?.stringValue ?? result["learned"]?["event_id"]?.stringValue
                    ?? garment.v3.careSuggestion?.learned?.eventID
                onCareAnswer?(garment, eventID)
            }
            if let cardJSON = result["card"], let card = try? cardJSON.decode(PurchaseCard.self) { store.upsert(card) }
        } else if let cardJSON = result["card"], let card = try? cardJSON.decode(PurchaseCard.self) {
            store.upsert(card)  // tryon/from_card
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
        guard isConnected, compatibility.isCompatible else { throw HAError.notConnected }
        do {
            let result = try await client.send(command, timeout: timeout)
            applyResult(result, of: command)
            return result
        } catch {
            noteUnexpected(error, command: command.name)
            throw error
        }
    }

    // MARK: Wears (v0.2.8)

    /// "Wore it": online it returns the server's wear id; offline it's queued.
    public func wear(_ garmentID: String) async -> WearReceipt {
        if isConnected, compatibility.isCompatible,
           let result = try? await call(.wear(garmentID)),
           let wear = try? result["wear"]?.decode(WearEntry.self) {
            return .server(garmentID: garmentID, wearID: wear.id)
        }
        let name = store.garment(garmentID)?.name ?? "that garment"
        let entry = store.enqueue(.wear(garmentID), label: "Wore it for \(name)", now: now())
        Task { await flushOutbox() }
        return .queued(garmentID: garmentID, seq: entry.seq)
    }

    /// The 10-second Undo: drop the queued wear, or undo the one the server logged.
    public func undoWear(_ receipt: WearReceipt) {
        switch receipt {
        case .server(let garmentID, let wearID):
            perform(.wearUndo(garmentID, wearID: wearID), label: "undoing Wore it")
        case .queued(let garmentID, let seq):
            if let entry = store.outbox.first(where: { $0.seq == seq }) {
                store.removeOutbox(entry)
            } else if let wearID = sentWears.removeValue(forKey: seq) {
                perform(.wearUndo(garmentID, wearID: wearID), label: "undoing Wore it")
            }
        }
    }

    /// A direct request whose failure is handled by the caller (no banner).
    public func callQuietly(_ command: LaundryCommand) async -> JSONValue? {
        try? await call(command)
    }

    // MARK: Phone taps

    /// A tag read with the iPhone. Online: `tap {uid}` so the server records it
    /// (unknown tags appear in Add everywhere). Offline: answered from the cache.
    public func tap(uid: String) async -> TapOutcome {
        if isConnected, compatibility.isCompatible {
            do {
                let result = try await client.send(.tap(uid: uid, deviceName: deviceName), as: TapResult.self)
                if let garment = result.garment { store.upsert(garment) }
                if result.linked { store.forgetUnknownTag(uid) }
                return TapOutcome(uid: uid, garment: result.garment, actions: result.availableActions, offline: false,
                                  linked: result.linked)
            } catch let error as HAError where !error.isTransient {
                noteUnexpected(error, command: "tap")
                store.addBanner(Banner(kind: .error, message: error.localizedDescription))
            } catch {}
        }
        let garment = store.garment(uid: uid)
        let wear = store.permissions.hasWearTracking
        return TapOutcome(uid: uid, garment: garment, actions: garment.map { Self.localActions($0, wear: wear, closets: store.closets.map(\.id)) } ?? [], offline: true)
    }

    /// Apply one of `available_actions` (queued, expires after 10 minutes).
    public func applyTap(uid: String, action: TapAction) {
        let name = store.garment(uid: uid)?.name ?? "that garment"
        perform(.tap(uid: uid, deviceName: deviceName, action: action.id), label: "your tap of \(name)")
    }

    /// The actions the server offers (app-api.md), for offline use.
    /// `closets`: the store's closets in order (v0.3.19: added ones too).
    public static func localActions(_ garment: Garment, wear: Bool = false,
                                    closets: [String] = Station.defaultClosets) -> [TapAction] {
        var actions = closets.map { TapAction(id: "put_away:\($0)") }
        actions.append(TapAction(id: "in_wash:\(garment.washBin)"))
        actions.append(TapAction(id: "drying:\(garment.dryType)"))
        if wear { actions += ["wore", "wearing", "out"].map { TapAction(id: $0) } }  // v0.3.0
        return actions
    }

    // MARK: Background refresh

    /// BGAppRefreshTask: catch up once and return.
    /// Connects if needed, waits for that connection's first sync (done by the
    /// usual connect path), sends the outbox, and closes the socket again if the
    /// app is still in the background. Stops early if the task is cancelled.
    public func backgroundRefresh(timeout: Duration = .seconds(25)) async -> Bool {
        diag("background", "refresh start")
        let before = syncedConnections
        let wasConnected = isConnected
        do {
            if !wasConnected { try await client.connectOnce() }
        } catch {
            diag("background", "refresh: can't connect: \(error.localizedDescription)", level: .warning)
            return false
        }
        if wasConnected {
            await syncChanges()
        } else {
            let deadline = ContinuousClock.now + timeout
            while syncedConnections == before, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        await flushOutbox()
        if isSuspended { await client.stop() }
        let ok = lastError == nil && !Task.isCancelled
        diag("background", "refresh end: \(ok ? "ok" : "incomplete")")
        return ok
    }
}
