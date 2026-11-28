import SwiftUI

/// Full screen when this app and the server can't work together. No reads or
/// writes happen while it shows; the cached data and queued changes are kept
/// for when the versions match again.
struct UpdateNeededView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let verdict: Compatibility.Verdict
    @State private var retrying = false

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Hub.Space.s5) {
                Image(systemName: isAppUpdate ? "arrow.down.app.fill" : "house.badge.exclamationmark.fill")
                    .font(.system(size: 64)).foregroundStyle(Hub.accent)
                    .accessibilityHidden(true)
                Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message).multilineTextAlignment(.center).foregroundStyle(Hub.muted)
                HubCard {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("This app", value: appVersion)
                        LabeledContent("Laundry Hub in Home Assistant", value: serverVersion)
                        if case .appTooOld(let api, _, let minClient) = verdict {
                            LabeledContent("Server API", value: "\(api)")
                            if let minClient { LabeledContent("Needs app build", value: "\(minClient) or newer") }
                        }
                    }
                    .font(.subheadline)
                }
                VStack(spacing: 10) {
                    if isAppUpdate {
                        Button { openUpdate() } label: {
                            Label("Update", systemImage: "arrow.down.circle").frame(maxWidth: .infinity, minHeight: Hub.touch)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("update-app")
                    } else {
                        Button { openHomeAssistant() } label: {
                            Label("Open Home Assistant", systemImage: "house").frame(maxWidth: .infinity, minHeight: Hub.touch)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("open-ha")
                    }
                    Button {
                        Task {
                            retrying = true
                            await model.engine?.recheck()
                            try? await Task.sleep(for: .seconds(2))
                            retrying = false
                        }
                    } label: {
                        Label(retrying ? "Checking…" : "Retry", systemImage: "arrow.clockwise").frame(maxWidth: .infinity, minHeight: Hub.touch)
                    }
                    .buttonStyle(.bordered)
                    .disabled(retrying)
                    .accessibilityIdentifier("update-retry")
                }
                Text("Your saved garments and any changes waiting to be sent stay on this iPhone until the versions match.")
                    .font(.footnote).foregroundStyle(Hub.muted).multilineTextAlignment(.center)
            }
            .padding(Hub.Space.s5)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Hub.surface)
        .accessibilityIdentifier(isAppUpdate ? "app-update-needed" : "server-update-needed")
    }

    private var isAppUpdate: Bool { if case .appTooOld = verdict { true } else { false } }

    private var title: String { isAppUpdate ? "Update Laundry Hub" : "Update Laundry Hub in Home Assistant" }

    private var message: String {
        switch verdict {
        case .appTooOld:
            "Your Home Assistant has a newer Laundry Hub that this app version can't use. Update the app to continue."
        case .serverTooOld(_, let needs):
            "This app needs Laundry Hub \(needs) or newer. Update it in Home Assistant → Settings → Marketplace (HACS)."
        case .compatible:
            ""
        }
    }

    private var serverVersion: String {
        switch verdict {
        case .appTooOld(_, let version, _), .serverTooOld(let version, _): version ?? model.store.apiInfo?.integrationVersion ?? "?"
        case .compatible: model.store.apiInfo?.integrationVersion ?? "?"
        }
    }

    private func openUpdate() {
        let info = Bundle.main.infoDictionary
        guard let url = (info?["LHUpdateURL"] as? String).flatMap(URL.init(string:)) else { return }
        openURL(url) { accepted in
            if !accepted, let fallback = (info?["LHUpdateFallbackURL"] as? String).flatMap(URL.init(string:)) {
                openURL(fallback)
            }
        }
    }

    private func openHomeAssistant() {
        let path = "/hacs/dashboard"
        guard let app = URL(string: "homeassistant://navigate\(path)") else { return }
        openURL(app) { accepted in
            if !accepted, let base = model.account?.server.primary { openURL(base.appending(path: path)) }
        }
    }
}
