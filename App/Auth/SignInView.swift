import AuthenticationServices
import HAClient
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var discovered: [DiscoveredServer] = []
    @State private var internalURL = ""
    @State private var externalURL = ""
    @State private var token = ""
    @State private var showAdvanced = false
    @State private var busy = false
    @State private var error: String?
    @State private var browser = ServerBrowser()

    var server: ServerConfig? {
        let internalURL = ServerConfig.normalize(internalURL)
        let externalURL = ServerConfig.normalize(externalURL)
        guard internalURL != nil || externalURL != nil else { return nil }
        return ServerConfig(internalURL: internalURL, externalURL: externalURL)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Hub.Space.s5) {
                    header
                    if !discovered.isEmpty { discoveredList }
                    manualEntry
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Hub.problem)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Hub.problem.opacity(0.08), in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                            .accessibilityIdentifier("signin-error")
                    }
                    Button {
                        Task { await signInWithHA() }
                    } label: {
                        Label(busy ? "Signing in…" : "Sign in with Home Assistant", systemImage: "person.badge.key")
                            .frame(maxWidth: .infinity, minHeight: Hub.touch)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(server == nil || busy)
                    .accessibilityIdentifier("signin")

                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) { advanced }
                        .tint(Hub.ink)

                    Divider()
                    // 1.5: in every build, for App Review and anyone without a server yet.
                    Button {
                        Task { await model.startDemo() }
                    } label: {
                        Label("Try the demo", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: Hub.touch)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("demo")
                    .accessibilityHint("A sample household on this iPhone. No server needed.")
                    Text("A sample household on this iPhone, with no server needed. Nothing you do there is sent anywhere.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                    Text("Nothing leaves your phone except to your own Home Assistant. No accounts, no analytics.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                }
                .padding(Hub.Space.s5)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Hub.surface)
            .task {
                for await servers in browser.servers() { discovered = servers }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "washer")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(Hub.accent)
                .accessibilityHidden(true)
            Text("Laundry Hub").font(.largeTitle.bold())
            Text("Your closet, wash bins and tags, from Home Assistant.")
                .font(.body).foregroundStyle(Hub.muted)
        }
    }

    private var discoveredList: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Found on your network")
            ForEach(discovered) { found in
                Button {
                    internalURL = found.internalURL?.absoluteString ?? ""
                    externalURL = found.externalURL?.absoluteString ?? ""
                } label: {
                    HStack {
                        Image(systemName: "house.fill").foregroundStyle(Hub.accent)
                        VStack(alignment: .leading) {
                            Text(found.name).font(.body.weight(.semibold))
                            Text(found.internalURL?.absoluteString ?? "").font(.footnote).foregroundStyle(Hub.muted)
                        }
                        Spacer()
                        if internalURL == found.internalURL?.absoluteString {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Hub.accent)
                        }
                    }
                    .padding(12)
                    .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Home Assistant address")
            TextField("Home address, e.g. http://homeassistant.local:8123", text: $internalURL)
                .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("internal-url")
            TextField("Remote address (optional), e.g. https://ha.example.com", text: $externalURL)
                .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
            Text("At home the app uses the home address; elsewhere it falls back to the remote one.")
                .font(.footnote).foregroundStyle(Hub.muted)
        }
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Use a long-lived access token (Home Assistant → your profile → Security). For development and setups where the web sign-in doesn't work.")
                .font(.footnote).foregroundStyle(Hub.muted)
            SecureField("Long-lived access token", text: $token)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("llat")
            Button("Use this token") { Task { await signInWithToken() } }
                .buttonStyle(.bordered)
                .disabled(server == nil || token.isEmpty || busy)
        }
        .padding(.top, 8)
    }

    // MARK: Actions

    private func signInWithHA() async {
        guard let server else { return }
        busy = true
        error = nil
        defer { busy = false }
        guard let base = await EndpointSelector().choose(server) else {
            error = HAError.noServerReachable.localizedDescription
            return
        }
        let state = UUID().uuidString
        do {
            let callback = try await webAuth.authenticate(
                using: HAAuth.authorizeURL(base: base, state: state),
                callbackURLScheme: HAAuth.callbackScheme,
                preferredBrowserSession: .ephemeral
            )
            let code = try HAAuth.code(from: callback, expectedState: state)
            let tokens = try await HAAuth.exchange(code: code, base: base)
            try await model.signIn(server: server, credentials: .oauth(tokens))
        } catch let authError as ASWebAuthenticationSessionError where authError.code == .canceledLogin {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func signInWithToken() async {
        guard let server else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await model.signIn(server: server, credentials: .longLived(token.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
