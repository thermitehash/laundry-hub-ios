import FakeHA
import Foundation
import HAClient
import Network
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
    let notifications = NotificationsController()
    /// The demo's in-process fake Home Assistant ("Try the demo", or `-demo`
    /// in UI tests). 1.5: in release builds too, for App Review and anyone
    /// without a server. Its account is never saved, and its cache is wiped
    /// when the demo ends or the app next launches.
    private(set) var demoServer: FakeHAServer?
    /// Launched with `-demo` (DEBUG only): nothing touches disk or the widgets.
    let isSampleProcess: Bool
    /// First launch after an install (no marker, nothing left from an earlier
    /// launch): Keychain items survive app deletion, so the old token goes.
    @ObservationIgnored private let isFreshInstall: Bool
    @ObservationIgnored private static let installMarker = "installedBuild"

    @ObservationIgnored private let keychain = KeychainStore(service: "LaundryHub", accessGroup: SharedConfig.keychainGroup)
    @ObservationIgnored private static let accountKey = "account"
    @ObservationIgnored private let arguments = ProcessInfo.processInfo.arguments

    var isDemo: Bool { account?.isDemo == true }
    /// Sample data on screen: nothing reaches the widgets, notifications or background refresh.
    var isDemoSession: Bool { isSampleProcess || isDemo }
    var permissions: Permissions { store.permissions }

    /// The one source for every Server row in Settings: both saved addresses and
    /// the one the live connection uses. Recomputed on each connection change.
    var serverRoute: ServerRoute? {
        guard let account else { return nil }
        var connected: URL?
        if case .connected(let base) = engine?.connection { connected = base }
        return ServerRoute(server: account.server, connected: connected)
    }

    /// 1.9: an address pointing at another Home Assistant, and a Home address
    /// seen on this network (Settings → Home Assistant).
    private(set) var addressStatus = AddressStatus()
    /// "Not now" on the found-address suggestion: hidden until the next launch.
    var homeSuggestionDismissed = false

    /// The Home suggestion to show, if any.
    var homeSuggestion: URL? {
        guard !homeSuggestionDismissed, account?.server.internalURL == nil else { return nil }
        return addressStatus.homeSuggestion
    }

    /// Settings → Access token: "••••••abcd" for a long-lived token, nil otherwise.
    var maskedToken: String? {
        guard case .longLived(let token)? = account?.credentials else { return nil }
        return ServerRoute.maskToken(token)
    }

    @ObservationIgnored private var networkMonitor: NWPathMonitor?
    @ObservationIgnored private var lastPath: (status: NWPath.Status, interfaces: Set<String>)?

    private init() {
        #if DEBUG
        isSampleProcess = ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        isSampleProcess = false
        #endif
        // Checked before anything below creates the Diagnostics folder. A 1.4
        // upgrade has no marker yet but does have that folder, so it keeps its sign-in.
        // Anything an earlier launch left in the app's containers means an update: the
        // diagnostics folder, the photo cache or the app-private support folder itself.
        isFreshInstall = InstallCheck.isFreshInstall(
            markerPresent: UserDefaults.standard.string(forKey: Self.installMarker) != nil,
            priorState: [Self.privateDirectoryURL("Diagnostics"), Self.directoryURL("Photos"), Self.directoryURL("Outbox")]
        )
        UserDefaults.standard.set(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?", forKey: Self.installMarker)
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
        let demoNotifications = ProcessInfo.processInfo.arguments.contains("-demoNotifications")
        store.onChange = { store in
            let demo = AppModel.shared.isDemoSession
            if !demo || demoNotifications { AppModel.shared.notifications.replanSoon() }
            guard !demo else { return }  // sample data never reaches the widgets
            WidgetSummary.make(from: store).save(appGroup: SharedConfig.appGroup)
            AppModel.shared.updateIconBadge()
        }
        scanner.model = self
        notifications.attach(self)
        startNetworkMonitor()
    }

    /// Wi-Fi ↔ cellular, or joining/leaving a network: let the client re-pick
    /// home or remote so Settings updates without a relaunch.
    private func startNetworkMonitor() {
        #if DEBUG
        if isSampleProcess { return }  // the demo simulates its network (`-demoNetwork`)
        #endif
        let monitor = Self.makeNetworkMonitor()
        networkMonitor = monitor
    }

    /// Nonisolated on purpose: NWPathMonitor calls the handler on its own queue,
    /// and a closure formed on the main actor would trap there (the 1.0 wake crash).
    nonisolated private static func makeNetworkMonitor() -> NWPathMonitor {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { @Sendable path in
            let status = path.status
            let interfaces = Set(path.availableInterfaces.map { "\($0.type)" })
            let usesWiFi = path.usesInterfaceType(.wifi)
            Task { @MainActor in AppModel.shared.networkPathChanged(status: status, interfaces: interfaces, wifi: usesWiFi) }
        }
        monitor.start(queue: DispatchQueue(label: "LaundryHub.network"))
        return monitor
    }

    private func networkPathChanged(status: NWPath.Status, interfaces: Set<String>, wifi: Bool) {
        defer { lastPath = (status, interfaces) }
        guard let lastPath, lastPath.status != status || lastPath.interfaces != interfaces else { return }  // first callback, or nothing changed
        diag("network", "\(status == .satisfied ? "online" : "offline") via \(wifi ? "Wi-Fi" : "cellular or other")")
        guard status == .satisfied, let client = engine?.client else { return }
        Task { await client.networkChanged() }
    }

    /// App-private (not shared with the widget): diagnostics.
    static func privateDirectoryURL(_ name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: name)
    }

    static func privateDirectory(_ name: String) -> URL {
        let url = privateDirectoryURL(name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func directoryURL(_ name: String) -> URL {
        let base = SharedConfig.appGroup.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Library/Caches/LaundryHub/\(name)")
    }

    static func directory(_ name: String) -> URL {
        let url = directoryURL(name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Launch

    func launch() async {
        guard phase == .launching else { return }
        if arguments.contains("-resetData") { await wipeLocalData() }
        #if DEBUG
        if arguments.contains("-resetKeychain") { keychain.remove(Self.accountKey) }  // UI tests: start signed out
        #endif
        if isFreshInstall {
            // Reinstalled: a token left in the Keychain by the deleted copy must not sign this one in.
            keychain.remove(Self.accountKey)
            diag("auth", "fresh install: cleared any Keychain sign-in left from before")
        }
        #if DEBUG
        if isSampleProcess {
            await startDemo(member: arguments.contains("-member"))
            return
        }
        #endif
        if let saved = keychain.codable(Account.self, Self.accountKey) {
            await start(saved)
        } else {
            // Nothing signed in: anything cached is left from a demo (sign-out wipes too).
            if store.hasData { await wipeLocalData() }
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
        // The latest copy: the 1.8 address finder may already have added an address.
        let saved = await engine.client.account
        keychain.setCodable(saved, for: Self.accountKey)
        diag("auth", "signed in")
        await activate(saved, engine: engine)
    }

    /// "Try the demo" (and `-demo` in UI tests): a sample household on an
    /// in-process fake Home Assistant. Nothing goes over the network.
    func startDemo(member: Bool = false) async {
        if !isSampleProcess { await wipeLocalData() }
        let server = await DemoData.server(admin: !member)
        #if DEBUG
        await applyDemoArguments(to: server)
        #endif
        demoServer = server
        // A home address and a remote one, like a real install. `-demoNetwork remote`
        // simulates cellular (home doesn't answer); the default is home Wi-Fi.
        // `-demoFoundHome` (UI tests, screenshots): the Home address shows as found
        // automatically (1.8), as after signing in away from home.
        let found = arguments.contains("-demoFoundHome") ? FoundAddresses(instanceID: "demo", home: true) : nil
        // 1.9 screenshots: `-demoRemoteOnly` (signed in with Remote only, as Heather was),
        // `-demoToken` (a long-lived token, so Settings shows Access token → Replace).
        let home = arguments.contains("-demoRemoteOnly") ? nil : URL(string: "http://homeassistant.local:8123")
        var credentials: Credentials = member ? .longLived("member-token") : .demo
        if !member, arguments.contains("-demoToken") {
            await server.addUser(.init(token: DemoData.longLivedToken, role: .admin))
            credentials = .longLived(DemoData.longLivedToken)
        }
        let account = Account(server: ServerConfig(internalURL: home,
                                                   externalURL: URL(string: "https://nz78demo4kq.ui.nabu.casa"), name: "Demo home",
                                                   found: found),
                              credentials: credentials)
        let atHome = argument("-demoNetwork") != "remote"
        let selector = EndpointSelector(probe: { base, _ in base.host() == "homeassistant.local" ? atHome : true },
                                        verifier: { _, _ in true })
        // Demo accounts aren't saved: the demo always starts fresh.
        let engine = makeEngine(for: account, transport: FakeWebSocket.factory(server, latency: .milliseconds(15)),
                                http: FakeHTTP(server: server), demo: true, selector: selector)
        diag("lifecycle", "demo started")
        await activate(account, engine: engine)
        #if DEBUG
        // 1.9 screenshots: `-demoSuggestHome` (the "Use as Home?" row), `-demoMismatch`
        // (Home points at another Home Assistant).
        if arguments.contains("-demoSuggestHome") {
            addressStatus.homeSuggestion = URL(string: "http://192.168.1.38:8123")
        }
        if arguments.contains("-demoMismatch") { addressStatus.mismatched = [.home] }
        #endif
    }

    #if DEBUG
    /// UI-test scenarios, only for `-demo` launches.
    private func applyDemoArguments(to server: FakeHAServer) async {
        guard isSampleProcess else { return }
        // UI tests: `-demoAPIVersion 2` (app too old), `-demoServerTooOld`.
        if let index = arguments.firstIndex(of: "-demoAPIVersion"), arguments.indices.contains(index + 1),
           let version = Int(arguments[index + 1]) {
            await server.setAPIVersion(version)
            await server.setAPIVersionsSupported([version])  // no longer serves 1
        }
        if arguments.contains("-demoServerTooOld") { await server.setCapabilities([Capability.phoneTap]) }
        // v0.3 screens: `-demoV3 suggestions,fit,stillwant,out,drafts,linkBusy,listing`; `-demoV028` = an older server.
        if let scenario = argument("-demoV3") {
            await DemoData.applyScenario(scenario.split(separator: ",").map(String.init), to: server)
        }
        if arguments.contains("-demoV028") {
            await server.setIntegrationVersion("0.2.8")
            await server.setCapabilities(DemoData.capabilities.filter { Capability.minimumVersion($0).map { !$0.hasPrefix("0.3") } ?? true })
        }
    }
    #endif

    private func start(_ account: Account) async {
        let engine = makeEngine(for: account, transport: URLSessionWebSocketTransport.factory, http: URLSessionHTTP())
        await activate(account, engine: engine)
    }

    private func argument(_ name: String) -> String? {
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private func makeEngine(for account: Account, transport: @escaping TransportFactory, http: any HTTPTransport,
                            demo: Bool = false, selector: EndpointSelector = EndpointSelector()) -> SyncEngine {
        let keychain = keychain
        let key = Self.accountKey
        let persist: @Sendable (Account) -> Void = { account in
            guard !demo else { return }
            keychain.setCodable(account, for: key)
        }
        let tokens = TokenProvider(account: account, persist: persist)
        // 1.8: real accounts fill a missing Home/Remote address and check a found
        // Home address against the instance's uuid before using it. The demo doesn't.
        let chosen: EndpointSelector = demo ? selector : EndpointSelector(verifier: EndpointSelector.bonjour)
        let bonjour: LaundryClient.Nearby = { @Sendable in await ServerBrowser.nearby() }
        let nearby: LaundryClient.Nearby? = demo ? nil : bonjour
        let client = LaundryClient(tokens: tokens, transportFactory: transport, http: http, selector: chosen,
                                   nearby: nearby)
        let onChange: @Sendable (ServerConfig) -> Void = { [weak self] server in
            Task { @MainActor [weak self] in self?.foundAddressChanged(server, client: client) }
        }
        Task { await client.onServerChange(onChange) }
        let onStatus: @Sendable (AddressStatus) -> Void = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self, self.engine?.client === client else { return }
                self.addressStatus = status
            }
        }
        Task { await client.onStatusChange(onStatus) }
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
        // An address found between sign-in and here (the change callback skipped it).
        let latest = await client.account
        if latest.server != account.server { self.account?.server = latest.server }
        photos = PhotoCache(
            directory: Self.directory("Photos"),
            download: { try await client.download($0) },
            resign: { garmentID, filename, size in
                let result = try await client.send(.photoURL(garmentID: garmentID, filename: filename, size: size))
                guard let url = result["url"]?.stringValue else { throw HAError.badResponse("photo/url") }
                return url
            }
        )
        engine.onCareAnswer = { [weak self] garment, eventID in self?.announceCareAnswer(garment, eventID: eventID) }
        // A queued write failed: don't leave "Added to …" up next to "… wasn't saved".
        engine.onWriteFailed = { [weak self] _ in self?.dismissToast() }
        engine.start()
        phase = .signedIn
        if !account.isDemo { BackgroundRefresh.schedule() }
        scanner.checkPendingRequest()
        // Screenshots and UI tests: `-open laundryhub://garment/g1`.
        if let index = arguments.firstIndex(of: "-open"), arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]) {
            router.handle(url, scanner: scanner)
        }
    }

    /// The 1.8 address finder (or a Remove) changed the saved addresses: Settings follows.
    private func foundAddressChanged(_ server: ServerConfig, client: LaundryClient) {
        guard engine?.client === client else { return }
        account?.server = server
    }

    /// Settings → Remove on an address the app found by itself (1.8).
    func removeFoundAddress(_ which: ServerRoute.Using) async {
        await engine?.client.removeFoundAddress(which)
    }

    // MARK: Addresses and token (1.9)

    /// Settings → Home / Remote → Save: checks the typed address reaches the same
    /// Home Assistant with the current sign-in, then saves that slot only.
    /// Throws (and changes nothing) on any failure.
    func saveAddress(_ slot: ServerRoute.Using, text: String) async throws {
        guard let client = engine?.client else { return }
        guard let url = ServerConfig.normalize(text) else { throw AddressCheckError.invalid }
        try await client.checkAddress(url, for: slot)
        try await client.setAddress(slot, to: url)
        account = await client.account
    }

    /// Settings → Clear (never both).
    func clearAddress(_ slot: ServerRoute.Using) async throws {
        guard let client = engine?.client else { return }
        try await client.setAddress(slot, to: nil)
        account = await client.account
    }

    /// "Found 192.168.1.38:8123 on your network. Use as Home?" → Use.
    func useSuggestedHome() async throws {
        guard let url = homeSuggestion, let client = engine?.client else { return }
        try await client.checkAddress(url, for: .home)
        try await client.setAddress(.home, to: url)
        account = await client.account
    }

    func dismissHomeSuggestion() {
        homeSuggestionDismissed = true
        if let client = engine?.client { Task { await client.dismissHomeSuggestion() } }
    }

    /// Settings → Access token → Replace: saved only after it connects.
    func replaceToken(_ token: String) async throws {
        guard let client = engine?.client else { return }
        try await client.replaceToken(token)
        account = await client.account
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
        addressStatus = AddressStatus()
        demoServer = nil
        keychain.remove(Self.accountKey)
        notifications.clear()
        diag("auth", "signed out")
        await wipeLocalData()
        router.reset()
        phase = .signedOut
    }

    private func wipeLocalData() async {
        store.wipe()
        ReviewDrafts.removeAll()  // a cancelled review's choices belong to the account too
        await clearPhotos()
        photos = nil
        if !isSampleProcess { WidgetSummary.signedOut.save(appGroup: SharedConfig.appGroup) }
        updateIconBadge()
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
        // A product link shared to "Add to Laundry Hub" that couldn't finish there: Add picks it up.
        if phase == .signedIn, permissions.canSmartAdd, router.addRequest == nil,
           !(SharedConfig.defaults.stringArray(forKey: SharedConfig.sharedLinksKey) ?? []).isEmpty {
            router.add(uid: nil)
        }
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
        /// v0.3.0: who started it ("Waiting for a tap (Heather)…").
        var by: String?
    }

    /// The server keeps one session; starting another replaces it. Seeded from
    /// `data.link` after a full load so it survives a relaunch.
    private(set) var attachSession: AttachSession?

    func attachSession(for garmentID: String) -> AttachSession? {
        if let session = attachSession, session.garmentID == garmentID, session.until > .now { return session }
        if attachSession == nil, let link = store.meta.link, link.garmentID == garmentID,
           let until = HADate.parse(link.expires), until > .now {
            return AttachSession(garmentID: garmentID, replace: link.replace, until: until, by: link.by)
        }
        return nil
    }

    /// Someone else's session on another garment (v0.3.0): "Waiting for Alex to tap a tag on another garment."
    func otherAttachSession(excluding garmentID: String) -> (by: String?, until: Date)? {
        guard attachSession == nil || attachSession?.until ?? .distantPast < .now,
              let link = store.meta.link, link.garmentID != garmentID,
              let until = HADate.parse(link.expires), until > .now else { return nil }
        return (link.by, until)
    }

    /// Starts waiting for the next unknown tap. Returns the server's refusal when
    /// someone else is linking (v0.3.0 `link_busy`: "Alex is linking a tag — try again in 90s").
    @discardableResult
    func startAttach(_ garment: Garment, replace: Bool) async -> String? {
        guard let engine else { return nil }
        do {
            let result = try await engine.call(.attachTag(garment.id, replace: replace))
            let until = HADate.parse(result["waiting_until"]?.stringValue) ?? Date().addingTimeInterval(120)
            attachSession = AttachSession(garmentID: garment.id, replace: replace, until: until,
                                          by: result["by"]?.stringValue ?? store.userName)
            return nil
        } catch let error as HAError where error.code == "link_busy" {
            diag("attach", "refused: someone else is linking")
            return error.localizedDescription
        } catch let error as HAError where error == .notConnected {
            store.addBanner(Banner(kind: .info, message: "This needs a connection to Home Assistant. Try again when you're online."))
        } catch {
            store.addBanner(Banner(kind: .error, message: error.localizedDescription))
        }
        return nil
    }

    func cancelAttach(_ garmentID: String) {
        if attachSession?.garmentID == garmentID { attachSession = nil }
        store.clearAttachWait(for: garmentID)
        Task { _ = await call(.attachCancel(garmentID)) }
    }

    /// The open session, if any (ours, or the server's `data.link` after a relaunch).
    var anyAttachSession: AttachSession? {
        if let session = attachSession, session.until > .now { return session }
        if let link = store.meta.link, let garmentID = link.garmentID, let until = HADate.parse(link.expires), until > .now {
            return AttachSession(garmentID: garmentID, replace: link.replace, until: until, by: link.by)
        }
        return nil
    }

    /// "Add a garment" waits for an unknown tag. An Attach tag session would
    /// take that tap for its garment instead, so Add ends it on the server
    /// (`attach_cancel`) when it starts waiting and again when it closes.
    func endAttachSessionForAdd() {
        guard let session = anyAttachSession else { return }
        diag("add", "ending the attach session so the next tap is a new tag")
        attachSession = nil
        store.clearAttachWait()
        Task { _ = await call(.attachCancel(session.garmentID)) }
    }

    /// The Add sheet closed (Cancel, Discard, Done or a swipe): nothing of it
    /// stays running.
    func addFlowClosed() {
        router.addUID = nil
        router.addCard = nil
        if scanner.isScanning { scanner.cancel() }
        endAttachSessionForAdd()
    }

    /// The garment got its tag (a station or phone tap): the session is over.
    func attachFinished(_ garmentID: String) {
        if attachSession?.garmentID == garmentID { attachSession = nil }
        store.clearAttachWait(for: garmentID)
    }

    // MARK: Wore it (10 s Undo)

    struct UndoToast: Identifiable, Equatable {
        let id = UUID()
        var message: String
        var expires: Date
        /// "Undo", or another one-tap follow-up ("Add a reason"); nil = just the message.
        var actionLabel: String? = "Undo"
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

    /// A toast without Undo (v0.3 actions: "Back in the closet", "Listing written"…).
    func showToast(_ message: String, seconds: TimeInterval = 4, action: (label: String, run: () -> Void)? = nil) {
        let toast = UndoToast(message: message, expires: Date().addingTimeInterval(seconds), actionLabel: action?.label)
        undoToast = toast
        undoAction = action?.run
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if undoToast?.id == toast.id { undoToast = nil; undoAction = nil }
        }
    }

    /// Take down the current toast (a write it announced was refused).
    func dismissToast() {
        undoToast = nil
        undoAction = nil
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
                "Server: \(ServerRoute.masked(account?.server.primary) ?? "-") · Laundry Hub \(store.apiInfo?.integrationVersion ?? "?") · API \(store.apiInfo?.apiVersion ?? 0)",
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
        addPhoto(data, garmentID: garment.id, name: garment.name)
    }

    /// Also for a garment that's only queued (`local-…` id): the outbox sends the
    /// photo after the create and points it at the real id.
    func addPhoto(_ data: Data, garmentID: String, name: String) -> Bool {
        guard let jpeg = PhotoProcessor.jpeg(from: data), let file = try? outboxPhotos.save(jpeg) else {
            store.addBanner(Banner(kind: .error, message: "That photo couldn't be read."))
            return false
        }
        store.enqueue(LaundryCommand("photo/upload", ["garment_id": .string(garmentID)]),
                      label: "the photo of \(name)", kind: .photo, photoFile: file)
        Task { await engine?.flushOutbox() }
        return true
    }
}
