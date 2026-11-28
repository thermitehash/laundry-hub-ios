#if DEBUG
import FakeHA
#endif
import Foundation
import HAClient
import LaundryAPI
import Observation
import Store
import SwiftData
import UserNotifications

/// Everything the app shares: the account, the cache, the sync engine,
/// photo caches, settings and navigation.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable { case launching, signedOut, signedIn }

    static let shared = AppModel()

    private(set) var phase: Phase = .launching
    private(set) var account: Account?
    let store: LaundryStore
    private(set) var engine: SyncEngine?
    private(set) var photos: PhotoCache?
    let outboxPhotos: OutboxPhotoStore
    let router = Router()
    let settings = AppSettings()
    let scanner = ScanController()
    #if DEBUG
    /// Sample data for UI tests and development (`-demo`): an in-process fake
    /// Home Assistant and a memory-only cache. Never in release builds, never
    /// in the device store or the App Group.
    private(set) var demoServer: FakeHAServer?
    #endif
    /// Launched with `-demo` (DEBUG only): nothing touches disk or the widgets.
    let isSampleProcess: Bool

    @ObservationIgnored private let keychain = KeychainStore(service: "LaundryHub", accessGroup: SharedConfig.keychainGroup)
    @ObservationIgnored private static let accountKey = "account"
    @ObservationIgnored private let arguments = ProcessInfo.processInfo.arguments

    var isDemo: Bool { account?.isDemo == true }
    var permissions: Permissions { store.permissions }

    private init() {
        #if DEBUG
        isSampleProcess = ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        isSampleProcess = false
        #endif
        Diagnostics.shared.configure(directory: Self.privateDirectory("Diagnostics"))
        LaundryStore.log = { diag("cache", $0) }
        let info = Bundle.main.infoDictionary
        diag("lifecycle", "launch \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        let container: ModelContainer
        do {
            container = isSampleProcess
                ? try CacheSchema.previewContainer()
                : try CacheSchema.container(appGroup: SharedConfig.appGroup)
        } catch {
            // A cache that can't open is rebuilt from Home Assistant.
            diag("cache", "couldn't open the cache (\(error.localizedDescription)); using memory", level: .error)
            do {
                container = try CacheSchema.previewContainer()
            } catch {
                fatalError("SwiftData can't create even an in-memory store: \(error)")
            }
        }
        store = LaundryStore(container: container)
        outboxPhotos = OutboxPhotoStore(directory: Self.directory("Outbox"))
        let outboxPhotos = outboxPhotos
        store.photoURLForOutboxFile = { outboxPhotos.url($0) }
        let sample = isSampleProcess
        store.onChange = { store in
            guard !sample else { return }  // sample data never reaches the widgets
            WidgetSummary.make(from: store).save(appGroup: SharedConfig.appGroup)
            AppModel.shared.updateIconBadge()
        }
        scanner.model = self
    }

    /// App-private (not shared with the widget): diagnostics.
    static func privateDirectory(_ name: String) -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func directory(_ name: String) -> URL {
        let base = SharedConfig.appGroup.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appending(path: "Library/Caches/LaundryHub/\(name)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Launch

    func launch() async {
        guard phase == .launching else { return }
        if arguments.contains("-resetData") { await wipeLocalData() }
        #if DEBUG
        if isSampleProcess {
            await startDemo(member: arguments.contains("-member"))
            return
        }
        #endif
        if let saved = keychain.codable(Account.self, Self.accountKey) {
            await start(saved)
        } else {
            phase = .signedOut
        }
    }

    // MARK: Sign-in

    /// Called after OAuth or with a long-lived token. Throws when the server
    /// isn't usable (wrong version, integration missing, no access).
    func signIn(server: ServerConfig, credentials: Credentials) async throws {
        let account = Account(server: server, credentials: credentials)
        let engine = makeEngine(for: account, transport: URLSessionWebSocketTransport.factory, http: URLSessionHTTP())
        do {
            _ = try await engine.checkServer()
        } catch {
            diag("auth", "sign-in refused: \(error.localizedDescription)", level: .warning)
            await engine.client.stop()
            throw error
        }
        // A new sign-in always starts from an empty cache; the first connect
        // claims it for this (server, user) and does a full load.
        await wipeLocalData()
        keychain.setCodable(account, for: Self.accountKey)
        diag("auth", "signed in")
        await activate(account, engine: engine)
    }

    #if DEBUG
    func startDemo(member: Bool = false) async {
        let server = await DemoData.server(admin: !member)
        // UI tests: `-demoAPIVersion 2` (app too old), `-demoServerTooOld`.
        if let index = arguments.firstIndex(of: "-demoAPIVersion"), arguments.indices.contains(index + 1),
           let version = Int(arguments[index + 1]) {
            await server.setAPIVersion(version)
            await server.setAPIVersionsSupported([version])  // no longer serves 1
        }
        if arguments.contains("-demoServerTooOld") { await server.setCapabilities([Capability.phoneTap]) }
        demoServer = server
        let account = Account(server: ServerConfig(internalURL: URL(string: "http://demo.invalid"), externalURL: nil, name: "Demo home"),
                              credentials: member ? .longLived("member-token") : .demo)
        // Demo accounts aren't saved: the demo always starts fresh.
        let engine = makeEngine(for: account, transport: FakeWebSocket.factory(server, latency: .milliseconds(15)),
                                http: FakeHTTP(server: server), demo: true)
        await activate(account, engine: engine)
    }
    #endif

    private func start(_ account: Account) async {
        let engine = makeEngine(for: account, transport: URLSessionWebSocketTransport.factory, http: URLSessionHTTP())
        await activate(account, engine: engine)
    }

    private func makeEngine(for account: Account, transport: @escaping TransportFactory, http: any HTTPTransport,
                            demo: Bool = false) -> SyncEngine {
        let keychain = keychain
        let key = Self.accountKey
        let persist: @Sendable (Account) -> Void = { account in
            guard !demo else { return }
            keychain.setCodable(account, for: key)
        }
        let tokens = TokenProvider(account: account, persist: persist)
        let client = LaundryClient(tokens: tokens, transportFactory: transport, http: http)
        let engine = SyncEngine(store: store, client: client)
        engine.photoStore = outboxPhotos
        engine.deviceName = settings.deviceName
        engine.onWipe = { [weak self] in await self?.clearPhotos() }
        return engine
    }

    private func activate(_ account: Account, engine: SyncEngine) async {
        self.account = account
        self.engine = engine
        let client = engine.client
        photos = PhotoCache(
            directory: Self.directory("Photos"),
            download: { try await client.download($0) },
            resign: { garmentID, filename, size in
                let result = try await client.send(.photoURL(garmentID: garmentID, filename: filename, size: size))
                guard let url = result["url"]?.stringValue else { throw HAError.badResponse("photo/url") }
                return url
            }
        )
        engine.start()
        phase = .signedIn
        BackgroundRefresh.schedule()
        scanner.checkPendingRequest()
        // Screenshots and UI tests: `-open laundryhub://garment/g1`.
        if let index = arguments.firstIndex(of: "-open"), arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]) {
            router.handle(url, scanner: scanner)
        }
    }

    // MARK: Sign-out

    /// Sign out and delete everything on this device: cache, outbox, photos.
    func signOut() async {
        if let account, case .oauth(let tokens) = account.credentials, let base = account.server.primary {
            await HAAuth.revoke(tokens, base: base)
        }
        engine?.stop()
        engine = nil
        account = nil
        #if DEBUG
        demoServer = nil
        #endif
        keychain.remove(Self.accountKey)
        diag("auth", "signed out")
        await wipeLocalData()
        router.reset()
        phase = .signedOut
    }

    private func wipeLocalData() async {
        store.wipe()
        await clearPhotos()
        photos = nil
        if !isSampleProcess { WidgetSummary.signedOut.save(appGroup: SharedConfig.appGroup) }
    }

    /// Thumbnails and queued photo files belong to the account whose cache was wiped.
    private func clearPhotos() async {
        await photos?.removeAll()
        try? FileManager.default.removeItem(at: Self.directory("Photos"))
        _ = Self.directory("Photos")
        outboxPhotos.removeAll()
        _ = Self.directory("Outbox")
    }

    // MARK: Lifecycle

    @ObservationIgnored private var wentToBackground = false

    func didEnterBackground() {
        diag("lifecycle", "background")
        wentToBackground = true
        scanner.cancel()
        BackgroundRefresh.schedule()
        Task { await engine?.suspend() }
    }

    func didBecomeActive() {
        scanner.checkPendingRequest()
        guard let engine else { return }
        if wentToBackground || engine.isSuspended {
            diag("lifecycle", "active after background")
            wentToBackground = false
            Task { await engine.resume() }
        } else {
            Task { await engine.refresh() }
        }
    }

    // MARK: Attach tag (v0.2.8): one session at a time, 2 minutes

    struct AttachSession: Equatable {
        var garmentID: String
        var replace: Bool
        var until: Date
    }

    /// The server keeps one session; starting another replaces it. Seeded from
    /// `data.link` after a full load so it survives a relaunch.
    private(set) var attachSession: AttachSession?

    func attachSession(for garmentID: String) -> AttachSession? {
        if let session = attachSession, session.garmentID == garmentID, session.until > .now { return session }
        if attachSession == nil, let link = store.meta.link, link.garmentID == garmentID,
           let until = HADate.parse(link.expires), until > .now {
            return AttachSession(garmentID: garmentID, replace: link.replace, until: until)
        }
        return nil
    }

    func startAttach(_ garment: Garment, replace: Bool) async {
        guard let result = await call(.attachTag(garment.id, replace: replace)) else { return }
        let until = HADate.parse(result["waiting_until"]?.stringValue) ?? Date().addingTimeInterval(120)
        attachSession = AttachSession(garmentID: garment.id, replace: replace, until: until)
    }

    func cancelAttach(_ garmentID: String) {
        if attachSession?.garmentID == garmentID { attachSession = nil }
        Task { _ = await call(.attachCancel(garmentID)) }
    }

    /// The garment got its tag (a station or phone tap): the session is over.
    func attachFinished(_ garmentID: String) {
        if attachSession?.garmentID == garmentID { attachSession = nil }
    }

    // MARK: Wore it (10 s Undo)

    struct UndoToast: Identifiable, Equatable {
        let id = UUID()
        var message: String
        var expires: Date
        static func == (a: UndoToast, b: UndoToast) -> Bool { a.id == b.id }
    }

    private(set) var undoToast: UndoToast?
    @ObservationIgnored private var undoAction: (() -> Void)?

    func wore(_ garment: Garment) {
        guard let engine else { return }
        Task {
            let receipt = await engine.wear(garment.id)
            showUndo("Wore \(garment.name)") { engine.undoWear(receipt) }
        }
    }

    func showUndo(_ message: String, seconds: TimeInterval = 10, undo: @escaping () -> Void) {
        let toast = UndoToast(message: message, expires: Date().addingTimeInterval(seconds))
        undoToast = toast
        undoAction = undo
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if undoToast?.id == toast.id { undoToast = nil; undoAction = nil }
        }
    }

    func undoLast() {
        undoAction?()
        undoAction = nil
        undoToast = nil
    }

    // MARK: App icon badge

    @ObservationIgnored private var lastBadge = -1

    /// Purchases to review on the app icon, when turned on in Settings.
    func updateIconBadge(requestPermission: Bool = false) {
        let count = settings.iconBadge && phase == .signedIn ? store.purchasesToReview(for: permissions).count : 0
        Task {
            let center = UNUserNotificationCenter.current()
            if requestPermission {
                _ = try? await center.requestAuthorization(options: [.badge])
            }
            guard count != lastBadge else { return }
            lastBadge = count
            try? await center.setBadgeCount(count)
        }
    }

    // MARK: Sync settings

    /// Settings → Sync → Reset local data: keep the sign-in, reload everything.
    func resetLocalData() async {
        guard let engine else { return }
        await engine.resetLocalData()
    }

    /// Settings → Sync → Share diagnostics: a header plus the log (no tokens).
    func diagnosticsReport() -> URL? {
        let info = Bundle.main.infoDictionary
        var lines = [
            "Laundry Hub \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))",
            "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Generated \(Date().formatted(.iso8601))",
        ]
        if let engine {
            lines += [
                "Server: \(account?.server.primary?.host() ?? "-") · Laundry Hub \(store.apiInfo?.integrationVersion ?? "?") · API \(store.apiInfo?.apiVersion ?? 0)",
                "Role: \(store.apiInfo?.role.rawValue ?? "?") · user \(store.userName ?? "?")",
                "Connection: \(String(describing: engine.connection).replacingOccurrences(of: #"base: .*\)"#, with: ")", options: .regularExpression))",
                "Compatibility: \(engine.compatibility)",
                "Stored rev \(store.rev.map(String.init) ?? "-") · server rev \(store.serverRev.map(String.init) ?? "-")",
                "Last sync: \(store.lastSync?.formatted(.iso8601) ?? "never") · outbox \(store.outboxCount)",
                "Last error: \(engine.lastError ?? "none")",
                "Capabilities: \(store.apiInfo?.capabilities.joined(separator: ", ") ?? "-")",
            ]
        }
        return try? Diagnostics.shared.export(header: lines.joined(separator: "\n"))
    }

    // MARK: Writes (UI helpers)

    func perform(_ command: LaundryCommand, label: String) {
        engine?.perform(command, label: label)
    }

    /// Online-only request with a user-facing error banner on failure.
    @discardableResult
    func call(_ command: LaundryCommand, timeout: Duration = .seconds(60)) async -> JSONValue? {
        guard let engine else { return nil }
        do {
            return try await engine.call(command, timeout: timeout)
        } catch let error as HAError where error == .notConnected {
            store.addBanner(Banner(kind: .info, message: "This needs a connection to Home Assistant. Try again when you're online."))
        } catch {
            store.addBanner(Banner(kind: .error, message: error.localizedDescription))
        }
        return nil
    }

    /// Queue a photo upload (resized to the server's 1600 px JPEG first).
    func addPhoto(_ data: Data, to garment: Garment) -> Bool {
        guard let jpeg = PhotoProcessor.jpeg(from: data), let file = try? outboxPhotos.save(jpeg) else {
            store.addBanner(Banner(kind: .error, message: "That photo couldn't be read."))
            return false
        }
        store.enqueue(LaundryCommand("photo/upload", ["garment_id": .string(garment.id)]),
                      label: "the photo of \(garment.name)", kind: .photo, photoFile: file)
        Task { await engine?.flushOutbox() }
        return true
    }
}
