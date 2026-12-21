import SwiftUI

struct CareConfirmRoute: Hashable {}
struct ZoneSettingsRoute: Hashable { let zone: String }
struct WasherRoute: Hashable {}

/// A wash bin or dry type row in Settings (settings.js v0.3.12): two lines (swatch,
/// name, count, chevron; then the summary), the whole row opens the settings
/// (admins), "Light: …" only when one is assigned, outlined white swatches.
struct ZoneSettingsRow: View {
    @Environment(AppModel.self) private var model
    let zone: Zone

    var summary: String {
        var parts: [String] = []
        if model.permissions.hasWashSettings, let text = zone.summary, !text.isEmpty { parts.append(text) }
        if let light = zone.lightEntity, !light.isEmpty { parts.append("Light: \(light)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let editable = model.permissions.canEditZoneSettings
        let label = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                ZoneDot(zone.color, size: 14)
                Text(zone.name).fontWeight(.semibold).foregroundStyle(Hub.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(zone.usage) garment\(zone.usage == 1 ? "" : "s")").font(.footnote).foregroundStyle(Hub.muted)
                if editable {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted)
                }
            }
            .frame(minHeight: 28)
            if !summary.isEmpty {
                Text(summary).font(.footnote).foregroundStyle(Hub.muted)
                    .padding(.leading, 26)
                    .accessibilityIdentifier("zone-summary-\(zone.id)")
            }
        }
        .contentShape(Rectangle())
        if editable {
            Button { model.router.settingsPath.append(ZoneSettingsRoute(zone: zone.id)) } label: { label }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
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
    /// 1.12 (0.3.19 `manage_bins`): name and color, and Delete wash bin….
    @State private var name = ""
    @State private var color: [Int] = []
    @State private var deleting = false

    var zone: Zone? { model.store.zone(zoneID) }
    var isBin: Bool { zone?.type == ZoneType.washBin }
    var manages: Bool { isBin && model.permissions.canManageBins }
    var trimmedName: String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    var newName: String? { manages && !trimmedName.isEmpty && trimmedName != zone?.name ? trimmedName : nil }
    var newColor: [Int]? { manages && color.count == 3 && color != zone?.color ? color : nil }
    var nameInvalid: Bool { manages && (trimmedName.isEmpty || trimmedName.count > 40) }

    var changes: [String: JSONValue] {
        guard let zone else { return [:] }
        return isBin ? wash.changes(from: zone.washSettings ?? WashSettings())
            : dry.changes(from: zone.drySettings ?? DrySettings())
    }

    var body: some View {
        Form {
            if manages { identityForm }
            if isBin { washForm } else { dryForm }
            if manages, let zone { manageFooter(zone) }
        }
        .navigationTitle(zone?.name ?? "Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let zone else { return }
                    Task {
                        saving = true
                        // Settings first: a name or color change reloads Laundry Hub on the
                        // server (the bin is a config subentry), and the rename keeps the settings.
                        if await model.saveZoneSettings(zone, changes),
                           await model.updateBin(zone.id, name: newName, color: newColor) {
                            if changes.isEmpty { model.showToast("Saved") }
                            dismiss()
                        }
                        saving = false
                    }
                }
                .disabled((changes.isEmpty && newName == nil && newColor == nil) || nameInvalid || saving)
                .accessibilityIdentifier("zone-save")
            }
        }
        .onAppear {
            guard !loaded, let zone else { return }
            wash = zone.washSettings ?? WashSettings()
            dry = zone.drySettings ?? DrySettings()
            name = zone.name
            color = zone.color
            loaded = true
        }
        .navigationDestination(isPresented: $deleting) {
            if let zone { BinDeleteView(bin: zone) { deleting = false; dismiss() } }
        }
        .accessibilityIdentifier("zone-settings")
    }

    @ViewBuilder private var identityForm: some View {
        Section("Name") {
            TextField("Bin name", text: $name)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("bin-rename")
        }
        Section("Color") { BinColorPicker(color: $color) }
    }

    @ViewBuilder private func manageFooter(_ zone: Zone) -> some View {
        let counts = model.binCounts(zone.id)
        Section("Assigned") {
            HStack {
                Text("\(max(counts.all, zone.usage)) garment\(max(counts.all, zone.usage) == 1 ? "" : "s")")
                Spacer()
                if counts.inWash > 0 { Text("\(counts.inWash) in the wash now").font(.footnote).foregroundStyle(Hub.muted) }
            }
        }
        Section {
            Button("Delete wash bin…", role: .destructive) { deleting = true }
                .frame(maxWidth: .infinity)
                .disabled(model.store.washBins.count <= 1)
                .accessibilityIdentifier("bin-delete")
        } footer: {
            if model.store.washBins.count <= 1 { Text("Keep at least one wash bin.") }
        }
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
            TextField("Handling notes", text: $wash.notes, prompt: Text("Inside out, mesh bag, wash with like colors"), axis: .vertical)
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

/// Settings → Washer, as the panel lays it out (settings.js v0.3.12/v0.3.13): the
/// linked washer first (roles summary, Roles), then the mode chips with a helper
/// line, then the options. Every control saves on change ("Saved").
struct WasherSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var finding = false
    @State private var showRoles = false
    @State private var detected: WasherDetect?
    @State private var roles: [String: String?] = [:]
    @State private var confirmRemote = false
    @State private var candidates: [PowerCandidate]?
    @State private var threshold = ""
    @State private var quiet = ""
    @State private var dryWatts = ""
    @State private var powerText = ""

    var washer: WasherConfig { model.store.meta.washer ?? WasherConfig() }
    var linked: Bool { washer.deviceID != nil }

    static let modes: [(String, String)] = [("manual", "Manual"), ("power", "Power sensor"), ("device", "Linked washer")]
    static let modeHelp: [String: String] = [
        "manual": "Start load and Load done by hand; a timer from the bin's cycle length fills the gap.",
        "power": "A power sensor sees the washer run and finish (smart plug, CT clamp or panel circuit).",
        "device": "Follows the linked washer's own status and can set the bin's settings on it.",
        "off": "Loads aren't followed.",
    ]

    var body: some View {
        Form {
            if washer.isDisconnected { Section { WasherGoneBanner() } }
            linkedSection
            if showRoles, linked, let detected { rolesSection(detected) }
            modeSection
            optionsSection
            if washer.mode == "power" { powerSection }
        }
        .navigationTitle("Washer")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $finding) {
            NavigationStack { FindWasherSheet(excluding: nil) }
                .presentationDetents([.medium, .large])
        }
        .task(id: washer.mode) {
            if washer.mode == "power", candidates == nil, model.permissions.hasPowerCandidates {
                candidates = washer.powerCandidates.isEmpty ? await model.powerCandidates() : washer.powerCandidates
            }
        }
        .onAppear { syncFields() }
        .onChange(of: washer) { syncFields() }
        .confirmationDialog("Start the washer remotely?", isPresented: $confirmRemote, titleVisibility: .visible) {
            Button("Turn on remote start") { save(["remote_start": true]) }
        } message: {
            Text(model.permissions.hasRemoteStartAdmin
                 ? "When an admin taps Start load, Laundry Hub can start the washer too, if it allows remote control. It asks each time."
                 : "When someone taps Start load, Laundry Hub can start the washer if it allows remote control. Start load always asks first.")
        }
        .accessibilityIdentifier("washer-view")
    }

    // MARK: 1. The linked washer

    private var linkedSection: some View {
        Section {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(linked ? (washer.deviceName ?? "Washer") : "No washer linked").fontWeight(.semibold)
                    Text(linked ? (washer.profileName ?? "Generic") : "Link one to follow it and set its programs.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                    if linked, let line = washer.rolesLine, !line.isEmpty {
                        Text(line).font(.footnote).foregroundStyle(Hub.muted).accessibilityIdentifier("washer-roles-summary")
                    }
                    if let now = washer.status?.nowText { Text(now).font(.footnote).foregroundStyle(Hub.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    Button(linked ? "Change" : "Find washer") { finding = true }
                        .buttonStyle(.small)
                        .accessibilityIdentifier("washer-find")
                    if linked {
                        Button(showRoles ? "Hide roles" : "Roles") { toggleRoles() }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("washer-roles")
                    }
                }
            }
        } header: { Text("Linked washer") }
    }

    private func toggleRoles() {
        if showRoles { showRoles = false; return }
        guard let device = washer.deviceID else { return }
        Task {
            detected = await model.detectWasher(device)
            roles = washer.roles
            showRoles = detected != nil
        }
    }

    // MARK: 2. The mode

    private var modeSection: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(Self.modes, id: \.0) { mode, label in
                    Chip(label: label, isOn: washer.mode == mode, clears: false) {
                        if washer.mode != mode { save(["mode": .string(mode)]) }
                    }
                    .disabled(mode == "device" && !linked)
                    .accessibilityIdentifier("washer-mode-\(mode)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("washer-mode")
            Text(Self.modeHelp[washer.mode] ?? "").font(.footnote).foregroundStyle(Hub.muted)
                .accessibilityIdentifier("washer-mode-help")
        } header: { Text("Follow loads with") }
    }

    // MARK: 3. The options

    private var optionsSection: some View {
        Section {
            Toggle("Washer-dryer (washes and dries in one drum)", isOn: Binding(get: { washer.combo }, set: { save(["combo": .bool($0)]) }))
                .accessibilityIdentifier("washer-combo")
            linkToggle("Put the bin's settings on the washer", on: washer.applySettings, id: "washer-apply") {
                save(["apply_settings": .bool($0)])
            }
            linkToggle("Start it remotely when allowed", on: washer.remoteStart, id: "washer-remote-start") { on in
                if on { confirmRemote = true } else { save(["remote_start": false]) }
            }
        } header: { Text("Options") } footer: {
            Text("Settings go on the washer only when a load starts, and only while it isn't running.")
        }
    }

    /// Disabled with "Link a washer first" until a washer is linked.
    private func linkToggle(_ title: String, on: Bool, id: String, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !linked { Text("Link a washer first").font(.footnote).foregroundStyle(Hub.muted) }
            }
        }
        .disabled(!linked)
        .accessibilityIdentifier(id)
    }

    // MARK: Power sensor

    @ViewBuilder private var powerSection: some View {
        Section {
            if model.permissions.hasPowerCandidates {
                let list = candidates ?? washer.powerCandidates
                let chosen = washer.powerEntity.flatMap { id in list.contains { $0.entityID == id } ? nil : PowerCandidate(entityID: id, name: id) }
                Picker("Power sensor", selection: Binding(get: { washer.powerEntity }, set: { value in
                    save(["power_entity": value.map(JSONValue.string) ?? .null])
                })) {
                    Text("None").tag(String?.none)
                    ForEach((chosen.map { [$0] } ?? []) + list) { sensor in
                        VStack(alignment: .leading) {
                            Text(sensor.label)
                            Text(sensor.entityID).font(.footnote).foregroundStyle(Hub.muted)
                        }
                        .tag(Optional(sensor.entityID))
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("washer-power-sensor")
                if list.isEmpty, candidates != nil {
                    Text("No power sensors found yet.").font(.footnote).foregroundStyle(Hub.muted)
                }
            } else {
                // Before 0.3.12: the entity id by hand.
                TextField("sensor.washer_plug_power", text: $powerText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { save(["power_entity": powerText.isEmpty ? .null : .string(powerText)]) }
                    .accessibilityIdentifier("washer-power-entity")
            }
            if washer.powerEntity != nil {
                number("Running above (W)", $threshold, key: "power_threshold", id: "washer-threshold")
                if washer.powerQuietMinutes != nil || model.permissions.has(Capability.assignUnowned) {
                    number("Finished after quiet (min)", $quiet, key: "power_quiet_minutes", id: "washer-quiet", whole: true)
                    number("Drying draws above (W)", $dryWatts, key: "power_dry_watts", id: "washer-dry-watts")
                }
            }
        } header: { Text("Power sensor") } footer: {
            Text("Washer on a normal 120 V outlet: a power-monitoring smart plug rated for the load (15 A). On a 240 V circuit: a CT-clamp energy monitor or your panel's circuit sensor (for example SPAN). On a washer-dryer, a sustained draw above the drying level after the spin is taken as the dry phase.")
        }
    }

    private func number(_ title: String, _ text: Binding<String>, key: String, id: String, whole: Bool = false) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .keyboardType(whole ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
                .onSubmit { commit(text.wrappedValue, key: key, whole: whole) }
                .onChange(of: text.wrappedValue) { _, value in debounce(value, key: key, whole: whole) }
                .accessibilityIdentifier(id)
        }
    }

    @State private var pending: Task<Void, Never>?

    private func debounce(_ value: String, key: String, whole: Bool) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            commit(value, key: key, whole: whole)
        }
    }

    private func commit(_ value: String, key: String, whole: Bool) {
        guard let number = Double(value.replacingOccurrences(of: ",", with: ".")), number > 0 else { return }
        let current: Double? = switch key {
        case "power_threshold": washer.powerThreshold
        case "power_quiet_minutes": washer.powerQuietMinutes.map(Double.init)
        default: washer.powerDryWatts
        }
        guard current != number else { return }
        save([key: whole ? .number(number.rounded()) : .number(number)])
    }

    private func syncFields() {
        threshold = washer.powerThreshold.formatted(.number.grouping(.never))
        quiet = String(washer.powerQuietMinutes ?? 5)
        dryWatts = (washer.powerDryWatts ?? 700).formatted(.number.grouping(.never))
        powerText = washer.powerEntity ?? ""
    }

    private func save(_ changes: [String: JSONValue]) {
        Task { await model.configureWasher(changes, toast: "Saved") }
    }

    // MARK: Roles (behind "Roles")

    /// Two-line rows (the role, then the entity's friendly name with its id below),
    /// calculated roles shown as such, unfilled roles named.
    private func rolesSection(_ found: WasherDetect) -> some View {
        let summary = washer.rolesSummary ?? found.rolesSummary
        let byID = Dictionary(found.entities.map { ($0.entityID, $0) }, uniquingKeysWith: { a, _ in a })
        let filled = WasherConfig.roleOrder.filter { WasherConfig.entity(roles, $0) != nil || summary?.derived($0) != nil }
        let unfilled = WasherConfig.roleOrder.filter { WasherConfig.entity(roles, $0) == nil && summary?.derived($0) == nil }
        return Section {
            ForEach(filled, id: \.self) { role in roleRow(role, found: found, byID: byID, summary: summary) }
            if !unfilled.isEmpty {
                Text("Not exposed by this washer: \(unfilled.map(washer.roleLabel).joined(separator: ", "))")
                    .font(.footnote).foregroundStyle(Hub.muted)
                    .accessibilityIdentifier("washer-roles-missing")
                ForEach(unfilled, id: \.self) { role in roleRow(role, found: found, byID: byID, summary: summary) }
            }
            Button("Save roles") { saveRoles() }
                .accessibilityIdentifier("washer-save-roles")
        } header: {
            Text("Roles")
        } footer: {
            Text("Filled from \(found.device?.name ?? "the device"). Change any that are wrong. One entity per role.")
        }
    }

    @ViewBuilder
    private func roleRow(_ role: String, found: WasherDetect, byID: [String: WasherDetect.Entity], summary: RolesSummary?) -> some View {
        if WasherConfig.entity(roles, role) == nil, let derived = summary?.derived(role) {
            VStack(alignment: .leading, spacing: 2) {
                Text(washer.roleLabel(role))
                Text(derived.text).font(.footnote).foregroundStyle(Hub.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("washer-role-\(role)")
        } else {
            let missing = summary?.rolesMissing.contains(washer.roleLabel(role)) == true
            VStack(alignment: .leading, spacing: 4) {
                Picker(washer.roleLabel(role), selection: Binding(get: { WasherConfig.entity(roles, role) }, set: { roles[role] = .some($0) })) {
                    Text(missing ? "Not exposed by this washer" : "—").tag(String?.none)
                    ForEach(found.entities) { entity in Text(entity.name).tag(Optional(entity.entityID)) }
                }
                if let id = WasherConfig.entity(roles, role) {
                    Text(byID[id]?.entityID ?? id).font(.caption).foregroundStyle(Hub.muted)
                }
            }
            .accessibilityIdentifier("washer-role-\(role)")
        }
    }

    private func saveRoles() {
        let changed = WasherConfig.roleOrder.filter { WasherConfig.entity(roles, $0) != washer.entity(for: $0) }
        let payload = Dictionary(uniqueKeysWithValues: changed.map { ($0, WasherConfig.entity(roles, $0).map(JSONValue.string) ?? .null) })
        Task {
            if payload.isEmpty {
                showRoles = false
            } else if await model.configureWasher(["roles": .object(payload)], toast: "Roles saved") {
                showRoles = false
            }
        }
    }
}

/// Find washer (settings.js washerFindSheet, v0.3.12/v0.3.13): a spinner, then the
/// best match first, the rest under a collapsed "Other devices (N)", or "No washer
/// found" with the reason and Use Manual mode. Re-detect uses it too, with the power
/// sensors (`excluding` the washer that went away).
struct FindWasherSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let excluding: String?
    var showPower = false
    @State private var search: WasherSearch?
    @State private var power: [PowerCandidate] = []
    @State private var failed = false
    @State private var showOthers = false

    var body: some View {
        List {
            if let search {
                let devices = search.devices.filter { $0.id != excluding }
                let others = search.others.filter { $0.id != excluding }
                if devices.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No washer found").font(.headline)
                            if let reason = search.reason { Text(reason).font(.footnote).foregroundStyle(Hub.muted) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("washer-none")
                        Button("Use Manual mode") { Task { await model.useManualMode(); dismiss() } }
                            .accessibilityIdentifier("washer-use-manual")
                    }
                } else {
                    Section { ForEach(devices) { row($0) } }
                }
                if !others.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showOthers) {
                            ForEach(others) { row($0) }
                        } label: {
                            Text(showOthers ? "Hide other devices" : "Other devices (\(others.count))")
                        }
                        .accessibilityIdentifier("washer-other-devices")
                    }
                }
                if showPower, !power.isEmpty {
                    Section {
                        ForEach(power) { sensor in
                            Button {
                                Task {
                                    if await model.configureWasher(["mode": "power", "power_entity": .string(sensor.entityID)],
                                                                   toast: "Using \(sensor.name)") {
                                        dismiss()
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sensor.label).foregroundStyle(Hub.ink)
                                    Text(sensor.entityID).font(.footnote).foregroundStyle(Hub.muted)
                                }
                            }
                            .accessibilityIdentifier("redetect-power-\(sensor.entityID)")
                        }
                    } header: { Text("Or follow a power sensor") }
                }
            } else if failed {
                Section {
                    Text("The search failed.").foregroundStyle(Hub.muted)
                    Button("Try again") { Task { await load() } }
                    Button("Use Manual mode") { Task { await model.useManualMode(); dismiss() } }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching Home Assistant's devices…").foregroundStyle(Hub.muted)
                }
                .accessibilityIdentifier("washer-searching")
            }
        }
        .navigationTitle(excluding == nil ? "Find a washer" : "Re-detect")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task { await load() }
        .accessibilityIdentifier("washer-find-sheet")
    }

    private func load() async {
        failed = false
        search = nil
        guard let found = await model.washerSearch() else { failed = true; return }
        if showPower {
            if model.permissions.hasPowerCandidates {
                power = await model.powerCandidates()
            } else {
                power = model.store.meta.washer?.redetect?.powerSensors.map { PowerCandidate(entityID: $0.entityID, name: $0.name) }
                    ?? found.powerSensors
            }
        }
        search = found
    }

    private func row(_ device: WasherDevice) -> some View {
        Button {
            Task { if await model.linkWasher(device) { dismiss() } }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.name ?? device.id).fontWeight(.semibold).foregroundStyle(Hub.ink)
                        if device.best {
                            Text("Best match").font(.caption2.weight(.bold))
                                .padding(.horizontal, 8).padding(.vertical, 1)
                                .foregroundStyle(Hub.onAccent).background(Hub.accent, in: Capsule())
                                .accessibilityIdentifier("washer-best")
                        }
                    }
                    if !device.searchLine.isEmpty { Text(device.searchLine).font(.footnote).foregroundStyle(Hub.muted) }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted)
            }
        }
        .accessibilityIdentifier("washer-device-\(device.id)")
    }
}
