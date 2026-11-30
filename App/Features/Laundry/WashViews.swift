import SwiftUI

/// Pushed from Home's "Wash a bin" chips.
struct WashBinRoute: Hashable { let bin: String }

/// Home (home.js washCard): the load in progress, or "Wash a bin" with a chip per
/// bin that has something in it. A load that just finished: "Darks is done."
struct WashCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let permissions = model.permissions
        if permissions.hasLoads {
            if let load = model.store.meta.load, load.isRunning {
                LoadCard(load: load)
            } else {
                chooser
            }
        }
    }

    @ViewBuilder private var chooser: some View {
        let inWash = model.store.activeGarments.filter { $0.garmentState == .inWash }
        let bins = model.store.washBins.map { bin in (bin, inWash.filter { $0.washBin == bin.id }.count) }.filter { $0.1 > 0 }
        let done = model.store.meta.load.flatMap { $0.phase == "done" ? $0 : nil }
        if !bins.isEmpty || done != nil {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    if !bins.isEmpty {
                        Text("Wash a bin").font(.headline)
                        WasherGoneBanner()
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(bins, id: \.0.id) { bin, count in
                                    NavigationLink(value: WashBinRoute(bin: bin.id)) {
                                        HStack(spacing: 6) {
                                            ZoneDot(bin.color, size: 10)
                                            Text("\(bin.name) · \(count)")
                                        }
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 12).frame(minHeight: 36)
                                        .foregroundStyle(Hub.ink)
                                        .background(Hub.card, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Hub.borderStrong))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("wash-bin-\(bin.id)")
                                }
                            }
                        }
                        Text("Pick a bin to see its washer settings and what dries how.")
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                    if let done {
                        HStack {
                            Text("\(done.name) is done.").font(.subheadline)
                            Spacer(minLength: 4)
                            Button("Dismiss") { Task { await model.cancelLoad() } }.font(.subheadline)
                                .accessibilityIdentifier("load-dismiss")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wash-card")
        }
    }
}

/// "Washer not connected — settings shown as instructions" (0.3.9 `offline_text`).
/// The server switched to Manual after 10 minutes with every washer entity
/// unavailable, and never switches back on its own: an admin re-detects with
/// a washer or power sensor that's available now (never the one that went away).
struct WasherGoneBanner: View {
    @Environment(AppModel.self) private var model
    @State private var redetecting = false

    var body: some View {
        if let washer = model.store.meta.washer, washer.isDisconnected {
            VStack(alignment: .leading, spacing: 6) {
                Label(washer.bannerText, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Hub.warn)
                    .accessibilityIdentifier("washer-gone-text")
                if let name = washer.fallback?.deviceName, !name.isEmpty {
                    Text("\(name) has been unavailable, so loads use the timer.").font(.footnote).foregroundStyle(Hub.muted)
                }
                if model.permissions.canSetUpWasher {
                    // The same list as Find washer, plus power sensors; never the washer that went away.
                    Button("Re-detect") { redetecting = true }
                        .buttonStyle(.small)
                        .accessibilityIdentifier("washer-redetect")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.warnTint, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("washer-gone")
            .sheet(isPresented: $redetecting) {
                NavigationStack { FindWasherSheet(excluding: washer.fallback?.deviceID ?? "", showPower: true) }
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// 0.3.13 `by_hand`: "Set drying on the washer: Low · Less dry · 60 min (this
/// washer can't take drying settings)". Steps only: nothing implies they were applied.
/// 0.3.14 adds "Done, I set it" on a running load (`load/dry_set`); the panel's
/// home.js shows the same banner and button, and hides both once `hand_done`.
struct DryByHandBanner: View {
    let text: String
    /// Set on a load when the server has `dry_set_by_hand`; nil on a plan.
    var onDone: (() async -> Void)?
    @State private var busy = false

    var body: some View {
        // The panel's home.js: the steps and the button in one row, wrapping when there's no room.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                steps
                doneButton
            }
            VStack(alignment: .leading, spacing: 6) {
                steps
                doneButton
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Hub.warnTint, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dry-by-hand")
    }

    private var steps: some View {
        Label {
            Text("\(text) (this washer can't take drying settings)")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("dry-by-hand-text")
        } icon: {
            Image(systemName: "hand.point.up.left")
        }
        .font(.footnote)
        .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var doneButton: some View {
        if let onDone {
            Button {
                busy = true
                Task {
                    await onDone()
                    busy = false
                }
            } label: {
                Text("Done, I set it").font(.footnote.weight(.semibold)).fixedSize()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busy)
            .accessibilityIdentifier("dry-set-done")
        }
    }
}

/// Small photos of the garments in a group, "(suggested)" where the dry type isn't confirmed.
struct LoadRefStrip: View {
    @Environment(AppModel.self) private var model
    let refs: [LoadRef]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(refs) { ref in
                HStack(spacing: 6) {
                    if let garment = model.store.garment(ref.id) {
                        GarmentPhoto(garment: garment)
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    Text(ref.name).font(.footnote)
                    if ref.suggested { Text("(suggested)").font(.footnote).foregroundStyle(Hub.muted) }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Hub.card, in: Capsule())
                .overlay(Capsule().strokeBorder(Hub.border))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The load on Home (home.js load card): phase, the end, how it's followed, the
/// split, Wash done / Load done / Cancel, and 0.3.9's Pause washer / Resume.
struct LoadCard: View {
    @Environment(AppModel.self) private var model
    let load: Load
    @State private var confirmCancel = false

    var body: some View {
        let washer = model.store.meta.washer
        HubCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(load.name) · \(load.phaseLabel)").font(.headline)
                        .accessibilityIdentifier("load-phase")
                    Spacer(minLength: 4)
                    if let end = HADate.parse(load.shownEnd) {
                        Text("until about \(end.formatted(date: .omitted, time: .shortened))")
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                Text(load.modeLabel).font(.footnote).foregroundStyle(Hub.muted)
                WasherGoneBanner()
                if let status = load.status ?? (load.mode == "device" ? washer?.status : nil), let now = status.nowText {
                    Text(now).font(.footnote).foregroundStyle(Hub.muted)
                        .accessibilityIdentifier("load-status")
                }
                if !load.applied.isEmpty {
                    Text("Put on the washer: " + load.applied.filter { $0.role != "start" }
                        .map { "\(WashLabels.role($0.role)) \(WashLabels.value($0.role, $0.value))" }.joined(separator: " · ")
                        + (load.applied.contains { $0.role == "start" } ? " · started remotely" : ""))
                        .font(.footnote).foregroundStyle(Hub.muted)
                        .accessibilityIdentifier("load-applied")
                }
                if load.machineTotal > 0 {
                    Text(load.machineText).font(.subheadline)
                    if load.dry.needsHandSetting, let hand = load.dry.handText {
                        DryByHandBanner(text: hand, onDone: model.store.permissions.hasDrySetByHand && load.phase != "done"
                                        ? { await model.markDrySetByHand() } : nil)
                    } else if load.dry.byHand == true {
                        EmptyView()  // 0.3.14 `hand_done`: someone said they set it
                    } else if load.dry.byHand == nil, load.combo, washer?.dryIsInstruction == true, let label = load.dry.label {
                        Text("Set the dryer by hand: \(label)").font(.footnote).foregroundStyle(Hub.muted)
                    }
                    LoadRefStrip(refs: load.machine)
                }
                if load.takeOutTotal > 0 {
                    Text(load.takeOutLine).font(.subheadline)
                    LoadRefStrip(refs: load.takeOut)
                }
                HStack(spacing: 8) {
                    if load.phase == "washing", load.machineTotal > 0 {
                        Button("Wash done") { Task { await model.loadDone("wash") } }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("load-wash-done")
                    }
                    Button("Load done") { Task { await model.loadDone("all") } }
                        .buttonStyle(.smallProminent)
                        .accessibilityIdentifier("load-done")
                    // Pause for anyone the server offers it to; Resume only on `can_resume`
                    // (v0.3.14 makes that admin / remote-start only, server-side).
                    if model.permissions.canPauseLoads, load.canPause {
                        Button("Pause washer") { Task { await model.pauseLoad(resume: false) } }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("load-pause")
                    }
                    if model.permissions.canPauseLoads, load.canResume {
                        Button("Resume") { Task { await model.pauseLoad(resume: true) } }
                            .buttonStyle(.smallProminent)
                            .accessibilityIdentifier("load-resume")
                    }
                    Button("Cancel") { confirmCancel = true }.font(.subheadline)
                        .accessibilityIdentifier("load-cancel")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("load-card")
        .confirmationDialog("Forget this load?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Forget the load", role: .destructive) { Task { await model.cancelLoad() } }
        } message: {
            Text("Garments stay where they are. The washer isn't stopped.")
        }
    }
}

/// "Wash a bin": the bin's washer settings and the split by each garment's dry type.
struct WashBinView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bin: String
    @State private var plan: LoadPlan?
    @State private var loading = true
    @State private var confirmStart = false
    @State private var starting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s4) {
                if let plan {
                    content(plan)
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("Couldn't read the plan", systemImage: "wifi.exclamationmark",
                                           description: Text("This needs a connection to Home Assistant."))
                }
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle(plan?.name ?? model.store.zoneName(bin))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .accessibilityIdentifier("wash-bin-view")
    }

    private func load() async {
        loading = true
        plan = await model.loadPlan(bin)
        loading = false
    }

    @ViewBuilder private func content(_ plan: LoadPlan) -> some View {
        let washer = model.store.meta.washer
        WasherGoneBanner()
        HubCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Washer settings").font(.headline)
                Text(plan.settingsLine).font(.subheadline).accessibilityIdentifier("wash-settings")
                if !plan.notes.isEmpty { Text(plan.notes).font(.footnote).foregroundStyle(Hub.muted) }
                if washer?.isLinked != true || washer?.isDisconnected == true || plan.offline {
                    if plan.instructions.isEmpty {
                        Text("Set these on the washer by hand.").font(.footnote).foregroundStyle(Hub.muted)
                    } else {
                        // 0.3.9: the settings as written steps.
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set on the washer by hand:").font(.footnote.weight(.semibold))
                            ForEach(plan.instructions, id: \.self) { line in
                                Text("• \(line)").font(.footnote).foregroundStyle(Hub.muted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("plan-instructions")
                    }
                } else if washer?.applySettings == true {
                    Text("Start load puts these on the washer while it isn't running.").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if plan.machine.count > 0 {
            HubCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(plan.machine.text).font(.headline).accessibilityIdentifier("plan-machine")
                    if !plan.machine.reason.isEmpty {
                        Text(plan.machine.reason).font(.subheadline).foregroundStyle(Hub.muted)
                    }
                    if plan.machine.byHand, !plan.machine.handText.isEmpty {
                        DryByHandBanner(text: plan.machine.handText)
                    } else if plan.combo, washer?.dryIsInstruction ?? true, !plan.machine.label.isEmpty {
                        Text("Set the dryer by hand: \(plan.machine.label)").font(.footnote).foregroundStyle(Hub.muted)
                    }
                    LoadRefStrip(refs: plan.machine.garments)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if plan.takeOut.count > 0 {
            HubCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(plan.takeOut.text).font(.headline).accessibilityIdentifier("plan-take-out")
                    ForEach(plan.takeOut.groups) { group in
                        Text("\(group.name) (\(group.count)): \(group.instructions)").font(.subheadline).foregroundStyle(Hub.muted)
                        LoadRefStrip(refs: group.garments)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if plan.suggested > 0 {
            Text("\(plan.suggested) with care still suggested").font(.footnote).foregroundStyle(Hub.muted)
        }
        if let running = model.store.meta.load, running.isRunning {
            Text("\(running.name) is running. Finish it first: one load at a time.")
                .font(.footnote).foregroundStyle(Hub.warn)
        } else if model.permissions.canRunLoads {
            Button {
                if needsConfirm(washer) { confirmStart = true } else { start(plan) }
            } label: {
                Text("Start load").frame(maxWidth: .infinity, minHeight: Hub.touch)
            }
            .buttonStyle(.borderedProminent)
            .disabled(starting)
            .accessibilityIdentifier("load-start")
            .confirmationDialog(confirmTitle(washer), isPresented: $confirmStart, titleVisibility: .visible) {
                if remoteStartGated {
                    // 0.3.11: an admin chooses; without the confirm the machine isn't started.
                    Button("Start the washer too") { start(plan, remote: true) }
                    Button("Start load only") { start(plan) }
                } else {
                    Button("Start load") { start(plan) }
                }
            } message: {
                Text(confirmMessage(washer, plan))
            }
        }
    }

    /// 0.3.11 (`remote_start_admin`): the server starts the machine only for an
    /// admin who confirms, so only `remote_start_allowed` asks. Nobody else is asked.
    private var remoteStartGated: Bool {
        model.permissions.hasRemoteStartAdmin && model.store.meta.washer?.remoteStartAllowed == true
    }

    /// Before 0.3.11 a linked washer may start remotely for anyone: always ask first.
    /// Manual only starts a timer.
    private func needsConfirm(_ washer: WasherConfig?) -> Bool {
        if model.permissions.hasRemoteStartAdmin { return remoteStartGated }
        guard let washer, washer.mode == "device", !washer.isDisconnected else { return false }  // a fallen-back washer is Manual
        return model.permissions.isAdmin ? (washer.remoteStart || washer.applySettings) : true
    }

    private func confirmTitle(_ washer: WasherConfig?) -> String {
        if model.permissions.hasRemoteStartAdmin { return "Start the washer remotely too?" }
        return model.permissions.isAdmin && washer?.remoteStart == true ? "Start the washer now?" : "Start load?"
    }

    private func confirmMessage(_ washer: WasherConfig?, _ plan: LoadPlan) -> String {
        guard let washer else { return "" }
        if model.permissions.hasRemoteStartAdmin {
            return (washer.applySettings ? "\(plan.name)'s settings go on the washer while it isn't running. " : "")
                + "\"Start load only\" follows the load without starting the machine."
        }
        if !model.permissions.isAdmin {
            return "Laundry Hub puts \(plan.name)'s settings on the washer. If an admin turned on remote start, the washer starts now."
        }
        var parts: [String] = []
        if washer.applySettings { parts.append("Laundry Hub puts \(plan.name)'s settings on the washer while it isn't running.") }
        if washer.remoteStart {
            parts.append("Then it starts the washer remotely, if remote control is on at the washer.")
        }
        return parts.joined(separator: " ")
    }

    private func start(_ plan: LoadPlan, remote: Bool = false) {
        Task {
            starting = true
            if await model.startLoad(plan.washBin, name: plan.name, confirmRemoteStart: remote) { dismiss() }
            starting = false
        }
    }
}

/// Labels for settings and washer roles (settings.js, appliance.py).
enum WashLabels {
    static func role(_ role: String) -> String {
        (WasherConfig.defaultRoleLabels[role] ?? role.replacingOccurrences(of: "_", with: " ")).replacingOccurrences(of: " (W)", with: "")
    }

    static func value(_ role: String, _ value: String) -> String {
        switch role {
        case "water_temperature": WashScale.label(WashScale.temperature, value)
        case "spin": WashScale.label(WashScale.spin, value)
        case "soil": WashScale.label(WashScale.soil, value)
        case "detergent", "softener": WashScale.label(WashScale.amount, value)
        case "dry_heat": WashScale.label(WashScale.heat, value)
        case "dry_level": WashScale.label(WashScale.dryness, value)
        default: value
        }
    }
}
