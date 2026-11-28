import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false

    var body: some View {
        @Bindable var settings = model.settings
        let store = model.store
        let info = store.apiInfo
        List {
            Section("Home Assistant") {
                LabeledContent("Server", value: model.isDemo ? "Demo (sample data)" : (model.account?.server.name ?? model.account?.server.primary?.host() ?? "—"))
                if let base = connectedBase { LabeledContent("Using", value: base.absoluteString) }
                LabeledContent("Role", value: info?.role == .member ? "Member\(info?.owner.map { " · \(store.personName($0))" } ?? "")" : "Admin")
                    .accessibilityIdentifier("role")
                LabeledContent("Laundry Hub", value: info.map { "\($0.integrationVersion) · API \($0.apiVersion)" } ?? "—")
                Button("Open Laundry Hub options in Home Assistant") { openOptions() }
                    .disabled(model.isDemo)
                Button("Sign out", role: .destructive) { confirmSignOut = true }
                    .accessibilityIdentifier("signout")
            }

            Section {
                LabeledContent("Status", value: statusText)
                LabeledContent("Last sync", value: store.lastSync.map { Format.ago($0) } ?? "never")
                LabeledContent("Waiting to send", value: "\(store.outboxCount)")
                Button("Sync now") { Task { await model.engine?.refresh(full: true) } }
            } header: { Text("Sync") } footer: {
                if let error = model.engine?.lastError { Text(error) }
            }

            Section {
                TextField("Device name", text: $settings.deviceName)
                Picker("Default action for iPhone taps", selection: $settings.defaultTapAction) {
                    ForEach(AppSettings.tapActionChoices, id: \.id) { Text($0.label).tag($0.id) }
                }
                Toggle("Keep scanning after each tag", isOn: $settings.continuousScan)
            } header: { Text("iPhone taps") } footer: {
                Text("Taps show up in recent taps as “iPhone (\(settings.deviceName))”. iOS reads plain tags only while the app is open: press Scan (or the Control Center control), then hold the tag near the top of the phone. Continuous mode stops after a minute without a tap.")
            }

            Section("Wash bins") {
                ForEach(store.washBins) { zone in zoneRow(zone) }
            }
            Section("Dry types") {
                ForEach(store.dryTypes) { zone in zoneRow(zone) }
            }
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
                        if let error = status?.lastError { Text(error).font(.footnote).foregroundStyle(Hub.problem) }
                    }
                    NavigationLink("Purchase inbox", value: PurchasesRoute())
                }
            }
            Section {
                Text("Bins, dry types, stations and purchase emails are set up in Home Assistant. On-device data (cache and photos) is deleted when you sign out.")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out and delete local data", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text(store.outboxCount > 0 ? "\(store.outboxCount) change\(store.outboxCount == 1 ? " hasn't" : "s haven't") reached Home Assistant and will be lost." : "The cache and photos on this iPhone are deleted.")
        }
    }

    private var connectedBase: URL? {
        if case .connected(let base) = model.engine?.connection, !model.isDemo { return base }
        return nil
    }

    private var statusText: String {
        switch model.engine?.connection {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .signedOut: "Sign in again"
        default: "Offline"
        }
    }

    private func zoneRow(_ zone: Zone) -> some View {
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
                if !accepted, let base = model.account?.server.primary { openURL(base.appending(path: path)) }
            }
        }
    }
}
