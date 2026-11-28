import FakeHA
import Foundation
import HAClient
import LaundryAPI
import Observation
import Store
import SwiftData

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
    /// Demo mode: the in-app fake Home Assistant (also used by UI tests).
    private(set) var demoServer: FakeHAServer?

    @ObservationIgnored private let keychain = KeychainStore(service: "LaundryHub", accessGroup: SharedConfig.keychainGroup)
    @ObservationIgnored private static let accountKey = "account"
    @ObservationIgnored private let arguments = ProcessInfo.processInfo.arguments

    var isDemo: Bool { account?.isDemo == true }
    var permissions: Permissions { store.permissions }

    private init() {
        let container: ModelContainer
        do {
            container = try CacheSchema.container(appGroup: SharedConfig.appGroup)
        } catch {
            // A cache that can't open is rebuilt from Home Assistant.
            container = try! CacheSchema.container(appGroup: nil, inMemory: true)
        }
        store = LaundryStore(container: container)
        outboxPhotos = OutboxPhotoStore(directory: Self.directory("Outbox"))
        let outboxPhotos = outboxPhotos
        store.photoURLForOutboxFile = { outboxPhotos.url($0) }
        store.onChange = { store in
            WidgetSummary.make(from: store).save(appGroup: SharedConfig.appGroup)
        }
        scanner.model = self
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
        if arguments.contains("-demo") {
            await startDemo(member: arguments.contains("-member"))
            return
        }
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
            await engine.client.stop()
            throw error
        }
        keychain.setCodable(account, for: Self.accountKey)
        await activate(account, engine: engine)
    }

    func startDemo(member: Bool = false) async {
        let server = await DemoData.server(admin: !member)
        demoServer = server
        let account = Account(server: ServerConfig(internalURL: URL(string: "http://demo.invalid"), externalURL: nil, name: "Demo home"),
                              credentials: member ? .longLived("member-token") : .demo)
        // Demo accounts aren't saved: the demo always starts fresh.
        let engine = makeEngine(for: account, transport: FakeWebSocket.factory(server, latency: .milliseconds(15)),
                                http: FakeHTTP(server: server), demo: true)
        await activate(account, engine: engine)
    }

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
        demoServer = nil
        keychain.remove(Self.accountKey)
        await wipeLocalData()
        router.reset()
        phase = .signedOut
    }

    private func wipeLocalData() async {
        store.wipe()
        await photos?.removeAll()
        photos = nil
        try? FileManager.default.removeItem(at: Self.directory("Photos"))
        outboxPhotos.removeAll()
        _ = Self.directory("Outbox")
        WidgetSummary.signedOut.save(appGroup: SharedConfig.appGroup)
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
