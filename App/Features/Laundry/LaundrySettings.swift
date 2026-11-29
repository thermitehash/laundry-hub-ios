import SwiftUI

struct CareConfirmRoute: Hashable {}
struct ZoneSettingsRoute: Hashable { let zone: String }
struct WasherRoute: Hashable {}

/// A wash bin or dry type row in Settings: name, usage and (0.3.8) its one-line
/// settings; admins open the settings form.
struct ZoneSettingsRow: View {
    @Environment(AppModel.self) private var model
    let zone: Zone

    var body: some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            HStack {
                ZoneDot(zone.color, size: 16)
                Text(zone.name)
                Spacer()
                Text("\(zone.usage) garment\(zone.usage == 1 ? "" : "s")").font(.footnote).foregroundStyle(Hub.muted)
            }
            if model.permissions.hasWashSettings, let summary = zone.summary, !summary.isEmpty {
                Text(summary).font(.footnote).foregroundStyle(Hub.muted)
            }
        }
        if model.permissions.canEditZoneSettings {
            NavigationLink(value: ZoneSettingsRoute(zone: zone.id)) { label }
                .accessibilityIdentifier("zone-\(zone.id)")
        } else {
            label.accessibilityElement(children: .combine)
        }
    }
}

/// settings.js zoneForm: washer settings for a bin, dryer settings for a dry type.
/// Save sends only what changed; with nothing changed it's off.
struct ZoneSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let zoneID: String
    @State private var wash = WashSettings()
    @State private var dry = DrySettings()
    @State private var loaded = false
    @State private var saving = false

    var zone: Zone? { model.store.zone(zoneID) }
    var isBin: Bool { zone?.type == ZoneType.washBin }

    var changes: [String: JSONValue] {
        guard let zone else { return [:] }
        return isBin ? wash.changes(from: zone.washSettings ?? WashSettings())
            : dry.changes(from: zone.drySettings ?? DrySettings())
    }

    var body: some View {
        Form {
            if isBin { washForm } else { dryForm }
        }
        .navigationTitle(zone?.name ?? "Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let zone else { return }
                    Task {
                        saving = true
                        if await model.saveZoneSettings(zone, changes) { dismiss() }
                        saving = false
                    }
                }
                .disabled(changes.isEmpty || saving)
                .accessibilityIdentifier("zone-save")
            }
        }
        .onAppear {
            guard !loaded, let zone else { return }
            wash = zone.washSettings ?? WashSettings()
            dry = zone.drySettings ?? DrySettings()
            loaded = true
        }
        .accessibilityIdentifier("zone-settings")
    }

    @ViewBuilder private var washForm: some View {
        Section {
            TextField("Cycle", text: $wash.cycle, prompt: Text("Normal"))
                .accessibilityIdentifier("wash-cycle")
            picker("Water temperature", WashScale.temperature, $wash.waterTemperature)
            picker("Spin", WashScale.spin, $wash.spin)
            picker("Soil level", WashScale.soil, $wash.soil)
            picker("Detergent", WashScale.amount, $wash.detergent)
            picker("Softener / bleach compartment", WashScale.amount, $wash.softener)
        } header: { Text("Washer settings") }
        Section {
            Toggle("Bubble soak", isOn: $wash.bubbleSoak)
            Toggle("Extra rinse", isOn: $wash.extraRinse).accessibilityIdentifier("wash-extra-rinse")
            Toggle("Wrinkle prevent", isOn: $wash.wrinklePrevent)
            Stepper("Cycle length (min): \(wash.cycleMinutes)", value: $wash.cycleMinutes, in: 1...600, step: 5)
                .accessibilityIdentifier("wash-minutes")
        }
        Section {
            TextField("Handling notes", text: $wash.notes, prompt: Text("Inside out, mesh bag, wash with like colours"), axis: .vertical)
        } header: { Text("Handling notes") } footer: {
            Text("Drying is per garment: each garment's dry type decides how it dries, never the bin.")
        }
    }

    @ViewBuilder private var dryForm: some View {
        Section {
            picker("How it dries", WashScale.method, $dry.method)
            TextField("Cycle", text: $dry.cycle)
        }
        if dry.isMachine {
            Section {
                picker("Heat (machine)", WashScale.heat, Binding(get: { dry.heat ?? "medium" }, set: { dry.heat = $0 }))
                picker("Dryness level (machine)", WashScale.dryness, Binding(get: { dry.dryness ?? "normal" }, set: { dry.dryness = $0 }))
                Stepper("Time (min): \(dry.minutes.map(String.init) ?? "—")",
                        value: Binding(get: { dry.minutes ?? 60 }, set: { dry.minutes = $0 }), in: 1...600, step: 5)
            } header: { Text("Dryer settings") }
        } else {
            Section {
                TextField("Instructions (hang, lay flat, drip-dry)", text: $dry.instructions, axis: .vertical)
                    .accessibilityIdentifier("dry-instructions")
            } header: { Text("Instructions") }
        }
    }

    private func picker(_ title: String, _ options: [SettingOption], _ value: Binding<String>) -> some View {
        Picker(title, selection: value) {
            ForEach(options) { Text($0.label).tag($0.value) }
        }
    }
}

/// Settings → Washer (settings.js washerCard). Members see how loads are followed.
struct WasherSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.permissions.hasWasherLink || model.permissions.hasLoads {
            Section {
                let washer = model.store.meta.washer
                if model.permissions.canSetUpWasher {
                    NavigationLink(value: WasherRoute()) {
                        LabeledContent("Washer", value: summary(washer))
                    }
                    .accessibilityIdentifier("washer-settings")
                } else if let washer {
                    Text(washer.memberLine).foregroundStyle(Hub.muted)
                }
                if washer?.isDisconnected == true { WasherGoneBanner() }
            } header: { Text("Washer") }
        }
    }

    private func summary(_ washer: WasherConfig?) -> String {
        guard let washer else { return "Manual" }
        switch washer.mode {
        case "device": return washer.deviceName.map { "\($0) · \(washer.profileName ?? "Generic")" } ?? "Linked washer"
        case "power": return "Power sensor"
        case "off": return "Off"
        default: return "Manual (timer)"
        }
    }
}

/// The washer link: how loads are followed, washer-dryer, settings at start, remote
/// start (opt-in), the power sensor, the device and its 19 roles.
struct WasherSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var draft = WasherConfig()
    @State private var loaded = false
    @State private var devices: [WasherDevice]?
    @State private var detected: WasherDetect?
    @State private var roles: [String: String?] = [:]
    @State private var confirmRemote = false
    @State private var busy = false

    var washer: WasherConfig { model.store.meta.washer ?? WasherConfig() }

    var changes: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if draft.mode != washer.mode { out["mode"] = .string(draft.mode) }
        if draft.combo != washer.combo { out["combo"] = .bool(draft.combo) }
        if draft.applySettings != washer.applySettings { out["apply_settings"] = .bool(draft.applySettings) }
        if draft.remoteStart != washer.remoteStart { out["remote_start"] = .bool(draft.remoteStart) }
        if draft.powerEntity != washer.powerEntity { out["power_entity"] = draft.powerEntity.map(JSONValue.string) ?? .null }
        if draft.powerThreshold != washer.powerThreshold { out["power_threshold"] = .number(draft.powerThreshold) }
        return out
    }

    var body: some View {
        Form {
            if washer.isDisconnected { Section { WasherGoneBanner() } }
            Section {
                Picker("How loads are followed", selection: $draft.mode) {
                    ForEach(WashScale.modes) { Text($0.label).tag($0.value) }
                }
                .accessibilityIdentifier("washer-mode")
                Toggle("Washer-dryer (washes and dries in one drum)", isOn: $draft.combo)
                Toggle("Put the bin's settings on the washer", isOn: $draft.applySettings)
                Toggle("Start it remotely when allowed", isOn: Binding(get: { draft.remoteStart }, set: { on in
                    if on { confirmRemote = true } else { draft.remoteStart = false }
                }))
                .accessibilityIdentifier("washer-remote-start")
            } footer: {
                Text("Settings go on the washer only when a load starts, and only while it isn't running. Remote start is off unless you turn it on, works only when the washer allows remote control, and always asks before starting.")
            }
            if draft.mode == "power" {
                Section("Power sensor") {
                    TextField("sensor.washer_plug_power", text: Binding(get: { draft.powerEntity ?? "" },
                                                                         set: { draft.powerEntity = $0.isEmpty ? nil : $0 }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Stepper("Running above (W): \(draft.powerThreshold.formatted())", value: $draft.powerThreshold, in: 0.5...5000, step: 0.5)
                }
            }
            Section {
                Button("Save") {
                    Task {
                        busy = true
                        await model.configureWasher(changes)
                        busy = false
                    }
                }
                .disabled(changes.isEmpty || busy)
                .accessibilityIdentifier("washer-save")
            }
            Section {
                HStack {
                    Text(washer.deviceName.map { "\($0) · \(washer.profileName ?? "Generic")" } ?? "No washer linked")
                    Spacer()
                    if let now = washer.status?.nowText { Text(now).font(.footnote).foregroundStyle(Hub.muted) }
                }
                Button(washer.deviceID == nil ? "Find washer" : "Change washer") {
                    Task { devices = await model.washerDevices() }
                }
                .accessibilityIdentifier("washer-find")
                if let devices {
                    if devices.isEmpty {
                        Text("No washer or dryer found. Use Manual or a power sensor.").font(.footnote).foregroundStyle(Hub.muted)
                    }
                    ForEach(devices) { device in
                        Button {
                            Task {
                                busy = true
                                if await model.configureWasher(["device_id": .string(device.id), "mode": .string("device")],
                                                               toast: "Linked \(device.name ?? "the washer")") {
                                    self.devices = nil
                                    draft.mode = "device"
                                    detected = await model.detectWasher(device.id)
                                    roles = detected?.roles ?? [:]
                                }
                                busy = false
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(device.name ?? device.id)
                                if !device.detail.isEmpty { Text(device.detail).font(.footnote).foregroundStyle(Hub.muted) }
                            }
                        }
                        .accessibilityIdentifier("washer-device-\(device.id)")
                    }
                }
                if let device = washer.deviceID, detected == nil {
                    Button("Roles") {
                        Task {
                            detected = await model.detectWasher(device)
                            roles = washer.roles
                        }
                    }
                    .accessibilityIdentifier("washer-roles")
                }
            } header: { Text("Linked washer") }
            if let detected { rolesSection(detected) }
        }
        .navigationTitle("Washer")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            draft = washer
            loaded = true
        }
        .confirmationDialog("Start the washer remotely?", isPresented: $confirmRemote, titleVisibility: .visible) {
            Button("Turn on remote start") { draft.remoteStart = true }
        } message: {
            Text("When someone taps Start load, Laundry Hub can start the washer if it allows remote control. Only admins can turn this on, and Start load always asks first.")
        }
        .accessibilityIdentifier("washer-view")
    }

    /// The 19 roles, filled by detection; re-map any by hand.
    private func rolesSection(_ found: WasherDetect) -> some View {
        Section {
            ForEach(WasherConfig.roleOrder, id: \.self) { role in
                Picker(washer.roleLabel(role), selection: Binding(get: { roles[role] ?? nil }, set: { roles[role] = .some($0) })) {
                    Text("—").tag(String?.none)
                    ForEach(found.entities) { entity in
                        Text("\(entity.name) (\(entity.entityID))").tag(Optional(entity.entityID))
                    }
                }
                .accessibilityIdentifier("washer-role-\(role)")
            }
            Button("Save roles") {
                Task {
                    let changed = WasherConfig.roleOrder.filter { (roles[$0] ?? nil) != washer.entity(for: $0) }
                    let payload = Dictionary(uniqueKeysWithValues: changed.map { ($0, (roles[$0] ?? nil).map(JSONValue.string) ?? .null) })
                    if payload.isEmpty {
                        detected = nil
                    } else if await model.configureWasher(["roles": .object(payload)], toast: "Roles saved") {
                        detected = nil
                    }
                }
            }
            .accessibilityIdentifier("washer-save-roles")
        } header: {
            Text("Roles")
        } footer: {
            Text("Laundry Hub filled these from \(found.device?.name ?? "the device"). Change any that are wrong."
                 + (found.roles["dry_heat"] == .some(nil) && found.roles["dry_level"] == .some(nil)
                    ? " This washer has no dryer heat or dryness controls, so the dry choice is shown as an instruction." : ""))
        }
    }
}
