import HAClient
import LaundryAPI
import LaundryUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Add to Laundry Hub" in the share sheet: a product page from Safari or a
/// store app → the server's `import/preview` → the editable preview → Add
/// garment (`import/save`). It signs in with the app's shared keychain item.
/// Signed out, offline, or a store that blocks reading: the link waits in the
/// App Group and the app's Add sheet picks it up next time.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareRootView(model: model).tint(Hub.accent))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.start(with: items.flatMap { $0.attachments ?? [] }) }
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case reading
        case preview(SmartPreview)
        case saved(String)
        case parked(String)
        case failed(String)
    }

    var phase: Phase = .reading
    var link: URL?
    @ObservationIgnored var finish: () -> Void = {}
    @ObservationIgnored private var client: LaundryClient?
    @ObservationIgnored private(set) var base: URL?
    @ObservationIgnored private let keychain = KeychainStore(service: "LaundryHub", accessGroup: SharedConfig.keychainGroup)

    func start(with providers: [NSItemProvider]) async {
        guard let url = await Self.firstLink(in: providers) else {
            phase = .failed("There's no link to a product page in what you shared.")
            return
        }
        link = url
        guard let account = keychain.codable(Account.self, "account") else {
            park("Saved. Open Laundry Hub and sign in: the link waits in Add.")
            return
        }
        let keychain = keychain
        let tokens = TokenProvider(account: account, persist: { _ = keychain.setCodable($0, for: "account") })
        let client = LaundryClient(tokens: tokens)
        self.client = client
        do {
            try await client.connectOnce()
            base = await client.baseURL
            let info = try await client.send(.apiInfo, as: APIInfo.self)
            guard info.wardrobeEnabled, info.has(Capability.smartAdd) else {
                phase = .failed("Adding from a link needs Laundry Hub 0.3.4 with the wardrobe turned on.")
                return
            }
            let preview = try await client.send(.importPreview(url: url.absoluteString), as: SmartPreview.self, timeout: .seconds(90))
            phase = .preview(preview)
        } catch let error as HAError where error.code == "import_needs_screenshot" {
            park("\(error.localizedDescription) Open Laundry Hub to add one: the link waits in Add.")
        } catch let error as HAError where error.isTransient {
            park("Home Assistant isn't reachable right now. Saved: open Laundry Hub later and the link waits in Add.")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func save(_ preview: SmartPreview, _ result: SmartPreviewForm.Result) async -> String? {
        guard let client else { return "Not connected." }
        do {
            let garment = try await client.send(.importSave(token: preview.token, owner: result.owner, edits: result.edits,
                                                            images: result.images), as: Garment.self, timeout: .seconds(90))
            phase = .saved(garment.name)
            await client.stop()
            try? await Task.sleep(for: .seconds(1.2))
            finish()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func close() {
        Task { await client?.stop() }
        finish()
    }

    /// Keep the link for the app (App Group), so nothing shared is lost.
    private func park(_ message: String) {
        if let link {
            let defaults = SharedConfig.defaults
            var links = defaults.stringArray(forKey: SharedConfig.sharedLinksKey) ?? []
            if !links.contains(link.absoluteString) { links.append(link.absoluteString) }
            defaults.set(Array(links.suffix(10)), forKey: SharedConfig.sharedLinksKey)
        }
        phase = .parked(message)
    }

    /// A shared URL, or the first web link inside shared text ("Look at this! https://…").
    static func firstLink(in providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, isWeb(url) { return url }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = link(in: text) { return url }
        }
        return nil
    }

    static func link(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range).compactMap(\.url).first(where: isWeb)
    }

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }
}

struct ShareRootView: View {
    @Bindable var model: ShareModel

    var body: some View {
        NavigationStack {
            switch model.phase {
            case .reading:
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Reading the store page…").foregroundStyle(Hub.muted)
                    if let host = model.link?.host() { Text(host).font(.footnote).foregroundStyle(Hub.muted) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Hub.surface)
                .navigationTitle("Add to Laundry Hub")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.close() } } }
            case .preview(let preview):
                SmartPreviewForm(
                    preview: preview, persons: [], canChooseOwner: false, currency: preview.purchase?.currency,
                    resolveImage: { path in
                        if path.hasPrefix("http") { return URL(string: path) }
                        return model.base.flatMap { URL(string: path, relativeTo: $0)?.absoluteURL }
                    },
                    save: { await model.save(preview, $0) },
                    cancel: { model.close() }
                )
            case .saved(let name):
                message("checkmark.circle.fill", "Added \(name)", tint: Hub.ok)
            case .parked(let text):
                message("tray.and.arrow.down.fill", text, tint: Hub.accent)
            case .failed(let text):
                message("exclamationmark.triangle.fill", text, tint: Hub.warn)
            }
        }
    }

    private func message(_ symbol: String, _ text: String, tint: Color) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(tint)
            Text(text).multilineTextAlignment(.center).padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hub.surface)
        .navigationTitle("Add to Laundry Hub")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.close() } } }
    }
}
