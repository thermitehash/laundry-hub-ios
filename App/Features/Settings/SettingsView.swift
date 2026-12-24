import HAClient
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false
    @State private var confirmReset = false
    @State private var confirmRemove: ServerRoute.Using?
    @State private var diagnostics: URL?
    /// 1.9: the Add/Edit sheet for Home or Remote.
    @State private var editing: ServerRoute.Using?
    @State private var replacingToken = false
    /// 1.12 (0.3.19 `manage_bins`): the New wash bin sheet.
    @State private var addingBin = false
    @State private var editingCloset: ClosetsSection.ClosetEdit?

    var body: some View {
        @Bindable var settings = model.settings
        let store = model.store
        let info = store.apiInfo
        List {
            Section("Home Assistant") {
                let route = model.serverRoute
                // 1.9: an address that turned out to be another Home Assistant.
                ForEach([ServerRoute.Using.home, .remote].filter { model.addressStatus.mismatched.contains($0) }, id: \.self) { slot in
                    MismatchRow(slot: slot) { editing = slot }
                }
                if let suggestion = model.homeSuggestion {
                    HomeSuggestionRow(address: suggestion)
                }
                Button { editing = .home } label: {
                    AddressRow(slot: .home, address: route?.home, found: route?.homeFound == true)
                }
                .tint(.primary)
                .accessibilityIdentifier("server-home")
                if route?.homeFound == true {
                    Button("Remove found Home address", role: .destructive) { confirmRemove = .home }
                        .accessibilityIdentifier("remove-found-home")
                }
                Button { editing = .remote } label: {
                    AddressRow(slot: .remote, address: route?.remote, found: route?.remoteFound == true)
                }
                .tint(.primary)
                .accessibilityIdentifier("server-remote")
                if route?.remoteFound == true {
                    Button("Remove found Remote address", role: .destructive) { confirmRemove = .remote }
                        .accessibilityIdentifier("remove-found-remote")
                }
                CredentialRow { replacingToken = true }
                LabeledContent("Using") { UsingBadge(using: route?.using, connected: route?.active != nil) }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("server-using")
                if model.isDemo { LabeledContent("Data", value: "Demo (sample data)") }
                LabeledContent("Role", value: info?.role == .member ? "Member\(info?.owner.map { " · \(store.personName($0))" } ?? "")" : "Admin")
                    .accessibilityIdentifier("role")
                LabeledContent("Laundry Hub", value: info.map { "\($0.integrationVersion) · API \($0.apiVersion)" } ?? "—")
                Button("Open Laundry Hub options in Home Assistant") { openOptions() }
                    .disabled(model.isDemo)
                if model.isDemo {
                    // Nothing of the person's to lose: the demo's data is sample data.
                    Button("Leave the demo", role: .destructive) { Task { await model.signOut() } }
                        .accessibilityIdentifier("signout")
                } else {
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                        .accessibilityIdentifier("signout")
                }
            }

            Section {
                LabeledContent("Status", value: statusText)
                // Same route as the Home Assistant section: the address in use right now.
                LabeledContent("Server", value: syncServerText)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sync-server")
                LabeledContent("User", value: store.userName.map { $0.isEmpty ? "—" : $0 } ?? "—")
                    .accessibilityIdentifier("sync-user")
                LabeledContent("Revision", value: "\(store.rev.map(String.init) ?? "—") on iPhone · \(store.serverRev.map(String.init) ?? "—") on server")
                    .accessibilityIdentifier("sync-revs")
                LabeledContent("Last sync", value: store.lastSync.map { Format.ago($0) } ?? "never")
                LabeledContent("Waiting to send", value: "\(store.outboxCount)")
                if let error = model.engine?.lastError {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last error\(model.engine?.lastErrorAt.map { " · \(Format.ago($0))" } ?? "")").font(.footnote).foregroundStyle(Hub.muted)
                        Text(error).font(.footnote).foregroundStyle(Hub.problem)
                    }
                    .accessibilityElement(children: .combine)
                }
                Button("Sync now") { Task { await model.engine?.refresh(full: true) } }
                Button("Reset local data") { confirmReset = true }
                    .accessibilityIdentifier("reset-local-data")
                if let diagnostics {
                    ShareLink(item: diagnostics, subject: Text("Laundry Hub diagnostics")) {
                        Label("Share diagnostics", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("share-diagnostics")
                }
            } header: { Text("Sync") } footer: {
                Text("Reset local data deletes this iPhone's copy and reloads everything from Home Assistant. You stay signed in. Diagnostics hold connection and sync events only, never passwords or tokens.")
            }

            Section {
                TextField("Device name", text: $settings.deviceName)
                Picker("Default action for iPhone taps", selection: $settings.defaultTapAction) {
                    ForEach(AppSettings.tapActionChoices(closets: store.closets, current: settings.defaultTapAction), id: \.id) { Text($0.label).tag($0.id) }
                }
                Toggle("Keep scanning after each tag", isOn: $settings.continuousScan)
                if model.permissions.canSeePurchaseInbox {
                    Toggle("Purchases count on the app icon", isOn: $settings.iconBadge)
                        .accessibilityIdentifier("icon-badge")
                }
            } header: { Text("iPhone taps") } footer: {
                Text("Taps show up in recent taps as “iPhone (\(settings.deviceName))”. iOS reads plain tags only while the app is open: press Scan (or the Control Center control), then hold the tag near the top of the phone. Continuous mode stops after a minute without a tap.")
            }

            // v0.3: stats, wear & fit, this phone's notifications, and what the server has.
            UnownedGarmentsSection()
            WardrobeStatsSection()
            WearFitSettingsSection()
            DayScheduleSection(openOptions: openOptions)
            NotificationsSection()
            ServerFeaturesSection()

            // v0.3.19: closets are data; admins add, rename and delete them.
            ClosetsSection(editing: $editingCloset)
            Section {
                ForEach(store.washBins) { zone in zoneRow(zone) }
                if model.permissions.canManageBins {
                    Button { addingBin = true } label: { Label("Add wash bin", systemImage: "plus") }
                        .accessibilityIdentifier("add-bin")
                }
            } header: { Text("Wash bins") } footer: {
                if model.permissions.canManageBins {
                    Text("Each bin has its washer settings. Tap one to rename it, change its color or settings, or delete it.")
                } else if model.permissions.canEditZoneSettings {
                    Text("Each bin has its washer settings. Drying is per garment, by its dry type.")
                }
            }
            Section("Dry types") {
                ForEach(store.dryTypes) { zone in zoneRow(zone) }
            }
            // v0.3.8: the washer link; v0.3.7: learned care rules.
            WasherSection()
            if model.permissions.hasCareSuggest { CareRulesSection() }
            Section("Stations") {
                ForEach(store.meta.stationHealth) { health in
                    HStack {
                        Image(systemName: health.online == true ? "checkmark.circle.fill" : health.online == false ? "xmark.octagon.fill" : "questionmark.circle")
                            .foregroundStyle(health.online == true ? Hub.ok : health.online == false ? Hub.problem : Hub.muted)
                        VStack(alignment: .leading) {
                            Text(Station.label(health.station))
                            Text(health.configured ? "Last tap \(Format.ago(health.lastTap))" : "No device chosen").font(.footnote).foregroundStyle(Hub.muted)
                        }
                        Spacer()
                        Text(health.online == true ? "Online" : health.online == false ? "Offline" : "Unknown").font(.footnote).foregroundStyle(Hub.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if store.wardrobeEnabled, model.permissions.isAdmin {
                Section("Purchase emails") {
                    let status = store.meta.purchases
                    LabeledContent("Mailbox", value: status?.connected == true ? (status?.provider?.capitalized ?? "Connected") : "Not connected")
                    if status?.connected == true {
                        LabeledContent("Stores", value: "\(status?.stores ?? 0)")
                        LabeledContent("Last check", value: Format.ago(status?.lastCheck))
                        LabeledContent("Couldn't read", value: "\(status?.unreadable.count ?? 0) email\(status?.unreadable.count == 1 ? "" : "s")")
                        if let cleanup = status?.cleanup, !cleanup.isEmpty {
                            // v0.2.6's one-time cleanup: {removed, grouped} until seen.
                            HStack {
                                Text("Cleanup: \(cleanup["removed"] ?? 0) removed, \(cleanup["grouped"] ?? 0) grouped")
                                Spacer()
                                Button("Hide") {
                                    Task {
                                        _ = await model.call(.cleanupSeen)
                                        await model.engine?.refresh(full: true)
                                    }
                                }
                                .buttonStyle(.borderless)
                            }
                            .font(.footnote)
                        }
                        if let error = status?.lastError { Text(error).font(.footnote).foregroundStyle(Hub.problem) }
                        if (status?.unreadable.isEmpty == false) {
                            Button("Try unreadable emails again") {
                                Task {
                                    _ = await model.call(.retryUnreadable, timeout: .seconds(120))
                                    await model.engine?.refresh(full: true)
                                }
                            }
                        }
                    }
                    NavigationLink("Purchase inbox", value: PurchasesRoute())
                    Button("Open Configure in Home Assistant") { openOptions() }
                }
            }
            Section {
                ForEach(Self.optionalFeatures, id: \.capability) { feature in
                    let on = model.permissions.capabilities.contains(feature.capability)
                    HStack {
                        Text(feature.name)
                        Spacer()
                        if on {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Hub.ok).accessibilityLabel("Available")
                        } else {
                            Text("Needs Laundry Hub \(Compatibility.versionAdding(feature.capability))")
                                .font(.footnote).foregroundStyle(Hub.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Features from Home Assistant") } footer: {
                Text("Features appear when your Laundry Hub has them. Update it in Home Assistant → Settings → Marketplace (HACS).")
            }
            AboutSection()
            Section {
                Text("Bins, dry types, stations and purchase emails are set up in Home Assistant. On-device data (cache and photos) is deleted when you sign out.")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
        .navigationTitle("Settings")
        .sheet(item: $editing) { slot in AddressEditSheet(slot: slot) }
        .sheet(isPresented: $replacingToken) { TokenReplaceSheet() }
        .sheet(isPresented: $addingBin) { BinAddSheet() }
        .sheet(item: $editingCloset) { ClosetEditSheet(closet: $0.closet) }
        .task(id: store.lastSync) { diagnostics = model.diagnosticsReport() }
        .confirmationDialog("Reset local data?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Delete and reload", role: .destructive) { Task { await model.resetLocalData() } }
        } message: {
            Text(store.outboxCount > 0
                 ? "\(store.outboxCount) change\(store.outboxCount == 1 ? " hasn't" : "s haven't") reached Home Assistant and will be lost. Everything else reloads from Home Assistant."
                 : "This iPhone's copy is deleted and reloaded from Home Assistant. You stay signed in.")
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out and delete local data", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text(store.outboxCount > 0 ? "\(store.outboxCount) change\(store.outboxCount == 1 ? " hasn't" : "s haven't") reached Home Assistant and will be lost." : "The cache and photos on this iPhone are deleted.")
        }
        .confirmationDialog(confirmRemove == .remote ? "Remove the Remote address?" : "Remove the Home address?",
                            isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { which in
            Button("Remove", role: .destructive) { Task { await model.removeFoundAddress(which) } }
        } message: { which in
            Text(which == .home
                 ? "Laundry Hub found this address on your home network. It won't add it again until you sign in again."
                 : "Laundry Hub found this address in your Home Assistant settings. It won't add it again until you sign in again.")
        }
    }

    static let optionalFeatures: [(name: String, capability: String)] = [
        ("Phone taps", Capability.phoneTap),
        ("Purchase emails", Capability.purchases),
        ("Purchase quantities and history", Capability.purchaseGroups),
        ("Assigning purchases", Capability.purchaseAssign),
        ("Members add their own tags", Capability.memberEnroll),
        ("AI descriptions", Capability.aiDescribe),
        ("Import from a link", Capability.urlImport),
        ("Out pile", Capability.outState),
        ("Wear log", Capability.wearLog),
    ]

    private var syncServerText: String {
        // 1.9: the Remote address is masked here too.
        guard let route = model.serverRoute, let active = ServerRoute.label(route.active, slot: route.using) else { return "Not connected" }
        return route.using.map { "\(active) (\($0.rawValue))" } ?? active
    }

    private var statusText: String {
        switch model.engine?.connection {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .signedOut: "Sign in again"
        default: "Offline"
        }
    }

    @ViewBuilder private func zoneRow(_ zone: Zone) -> some View {
        if model.permissions.hasWashSettings {
            ZoneSettingsRow(zone: zone)
                .contextMenu {
                    if model.permissions.canManageZones, zone.lightEntity != nil {
                        Button("Flash \(zone.name) light", systemImage: "lightbulb") { Task { await model.call(.flashZone(zone.id)) } }
                    }
                }
        } else {
            plainZoneRow(zone)
        }
    }

    private func plainZoneRow(_ zone: Zone) -> some View {
        HStack {
            ZoneDot(zone.color, size: 16)
            Text(zone.name)
            Spacer()
            Text("\(zone.usage) garment\(zone.usage == 1 ? "" : "s")").font(.footnote).foregroundStyle(Hub.muted)
            if model.permissions.canManageZones, zone.lightEntity != nil {
                Button { Task { await model.call(.flashZone(zone.id)) } } label: { Image(systemName: "lightbulb") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Flash \(zone.name) light")
            }
        }
    }

    /// The HA companion app if installed (homeassistant://navigate), else the web UI.
    private func openOptions() {
        let path = "/config/integrations/integration/laundry_hub"
        if let app = URL(string: "homeassistant://navigate\(path)") {
            openURL(app) { accepted in
                // The address that works right now (remote on cellular), else the saved one.
                let base = model.serverRoute?.active ?? model.account?.server.primary
                if !accepted, let base { openURL(base.appending(path: path)) }
            }
        }
    }
}

/// Settings → Home Assistant → Home / Remote: the address (Remote masked,
/// 1.9), "Found automatically" under it when the app added it by itself (1.8),
/// and Add or Edit (1.9).
struct AddressRow: View {
    let slot: ServerRoute.Using
    let address: URL?
    let found: Bool

    var body: some View {
        let text = ServerRoute.label(address, slot: slot)
        LabeledContent {
            HStack(spacing: 8) {
                Text(text ?? "Not set")
                    .foregroundStyle(text == nil ? Hub.muted : .secondary)
                Text(address == nil ? "Add" : "Edit").foregroundStyle(Hub.accent)
            }
        } label: {
            Text(slot.rawValue).foregroundStyle(.primary)
            if found { Text("Found automatically") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(slot.rawValue), \(text ?? "not set")\(found ? ", found automatically" : "")")
        .accessibilityHint(address == nil ? "Adds the \(slot.rawValue) address" : "Edits the \(slot.rawValue) address")
    }
}

/// "Home" (green) or "Remote" (blue) in Settings → Home Assistant → Using.
struct UsingBadge: View {
    let using: ServerRoute.Using?
    let connected: Bool

    var body: some View {
        let text = using?.rawValue ?? (connected ? "Connected" : "Not connected")
        let tint: Color = switch using {
        case .home: Hub.ok
        case .remote: Hub.accent
        case nil: Hub.muted
        }
        Text(text)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// Settings → About (1.5): this build, the server it's talking to, and where
/// the privacy policy and support live (both on the integration's repo).
struct AboutSection: View {
    @Environment(AppModel.self) private var model

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func link(_ key: String) -> URL? {
        (Bundle.main.infoDictionary?[key] as? String).flatMap(URL.init(string:))
    }

    var body: some View {
        Section("About") {
            LabeledContent("App version", value: appVersion)
                .accessibilityIdentifier("about-app-version")
            LabeledContent("Server version", value: model.store.apiInfo.map { "Laundry Hub \($0.integrationVersion)" } ?? "Not connected")
                .accessibilityIdentifier("about-server-version")
            if let privacy = link("LHPrivacyURL") {
                Link(destination: privacy) { Label("Privacy policy", systemImage: "hand.raised") }
                    .accessibilityIdentifier("about-privacy")
            }
            if let support = link("LHSupportURL") {
                Link(destination: support) { Label("Support", systemImage: "questionmark.bubble") }
                    .accessibilityIdentifier("about-support")
            }
        }
    }
}
