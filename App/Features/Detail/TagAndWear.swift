import NFC
import SwiftUI

/// "No tag" badge for wardrobe-only garments (server v0.2.8).
struct NoTagBadge: View {
    var body: some View {
        Label("No tag", systemImage: "tag.slash")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Hub.warnTint, in: Capsule())
            .foregroundStyle(Hub.warn)
            .accessibilityLabel("No tag")
            .accessibilityIdentifier("no-tag-badge")
    }
}

/// Quick actions on the garment screen: Wore it (every garment, 10 s Undo), and
/// To laundry / Clean for untagged garments (tagged ones follow their taps).
struct GarmentQuickActions: View {
    @Environment(AppModel.self) private var model
    let garment: Garment

    var body: some View {
        let p = model.permissions
        let canWear = p.canWear(garment)
        let manual = !garment.isTagged && p.canManageTags(garment)
        if canWear || manual || !p.hasWearLog {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    FlowLayout {
                        if canWear {
                            Button { model.wore(garment) } label: {
                                Label("Wore it", systemImage: "figure.walk").frame(minHeight: Hub.touch)
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("wore-it")
                        }
                        if manual {
                            Button { model.perform(.manualState(garment.id, "to_laundry"), label: "\(garment.name) to laundry") } label: {
                                Label("To laundry", systemImage: "basket").frame(minHeight: Hub.touch)
                            }
                            .buttonStyle(.bordered)
                            .disabled(garment.garmentState == .inWash)
                            .accessibilityIdentifier("to-laundry")
                            Button { model.perform(.manualState(garment.id, "put_away"), label: "\(garment.name) clean") } label: {
                                Label("Clean", systemImage: "sparkles").frame(minHeight: Hub.touch)
                            }
                            .buttonStyle(.bordered)
                            .disabled(garment.garmentState == .putAway)
                            .accessibilityIdentifier("mark-clean")
                        }
                    }
                    if p.hasWearLog {
                        Text(wearLine).font(.subheadline).foregroundStyle(Hub.muted)
                            .accessibilityIdentifier("wear-stats")
                    } else {
                        NeedsVersionNote(feature: "Wore it", capability: Capability.wearLog)
                    }
                    if !garment.isTagged, let confidence = garment.stateConfidence, confidence < 0.6 {
                        Text("Set by hand \(Format.ago(garment.stateUpdated)); it may have changed since.")
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
            }
        }
    }

    private var wearLine: String {
        let count = garment.wearCount
        let times = count == 0 ? "Not worn yet" : "Worn \(count) time\(count == 1 ? "" : "s")"
        return garment.lastWorn.map { "\(times) · last \(Format.ago($0))" } ?? times
    }
}

/// Tags on the garment screen: list, Attach (next tap at a station or the Scan
/// button), Move tag here, Replace, Remove, and typing a tag ID (advanced).
/// The phone only ever reads tags.
struct GarmentTagSection: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var waitingUntil: Date?
    @State private var waitingReplace = false
    @State private var movingTag = false
    @State private var confirmRemove: String??
    @State private var typedUID = ""
    @State private var typedError: String?

    var body: some View {
        let p = model.permissions
        let manage = p.canManageTags(garment)
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Tags")
                    if !garment.isTagged, p.hasUntagged { NoTagBadge() }
                }
                ForEach(garment.uids, id: \.self) { uid in
                    HStack {
                        Image(systemName: "tag").foregroundStyle(Hub.accent)
                        Text(TagUID.display(uid)).font(.body.monospaced())
                        Spacer()
                        if manage {
                            Button(role: .destructive) { confirmRemove = .some(uid) } label: { Image(systemName: "minus.circle") }
                                .accessibilityLabel("Remove tag \(uid)")
                                .frame(minWidth: Hub.touch, minHeight: Hub.touch)
                        } else if garment.uids.count > 1, p.isAdmin {
                            Button(role: .destructive) {
                                model.perform(.updateGarment(garment.id, ["remove_uid": .string(uid)]), label: "removing a tag from \(garment.name)")
                            } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove tag \(uid)")
                        }
                    }
                }
                if !garment.isTagged {
                    Text("Wardrobe only: no station sees it, so its laundry state is set by hand.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                }
                if manage {
                    if let waitingUntil, waitingUntil > .now {
                        waitingCard(until: waitingUntil)
                    } else {
                        tagButtons
                    }
                    DisclosureGroup("Enter a tag ID (advanced)") {
                        HStack {
                            TextField("04A1B2C3D4E5F6", text: $typedUID)
                                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                                .font(.body.monospaced()).textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("typed-tag")
                            Button("Attach") { attachTyped() }.buttonStyle(.bordered).disabled(typedUID.isEmpty)
                        }
                        if let typedError { Text(typedError).font(.footnote).foregroundStyle(Hub.problem) }
                    }
                    .font(.subheadline)
                } else if !p.hasUntagged, p.isAdmin {
                    NeedsVersionNote(feature: "Attaching, moving and removing tags", capability: Capability.untaggedGarments)
                }
            }
        }
        .onChange(of: garment.uids) { waitingUntil = nil }
        .sheet(isPresented: $movingTag) {
            NavigationStack { MoveTagPicker(target: garment) }
                .presentationDetents([.large])
                .scanButton()
        }
        .confirmationDialog(removeTitle, isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let uid = confirmRemove {
                    model.perform(.removeTag(garment.id, uid: uid), label: "removing a tag from \(garment.name)")
                }
                confirmRemove = nil
            }
        } message: {
            Text("The tag becomes unknown again. The garment's history is kept.")
        }
    }

    private var removeTitle: String {
        switch confirmRemove {
        case .some(.some(let uid)): "Remove tag \(TagUID.display(uid))?"
        default: "Remove every tag?"
        }
    }

    @ViewBuilder private var tagButtons: some View {
        FlowLayout {
            Button { startWaiting(replace: false) } label: {
                Label(garment.isTagged ? "Add a tag" : "Attach tag", systemImage: "tag.badge.plus").frame(minHeight: Hub.touch)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("attach-tag")
            Button { movingTag = true } label: {
                Label("Move tag here", systemImage: "arrow.right.arrow.left").frame(minHeight: Hub.touch)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("move-tag-here")
            if garment.isTagged {
                Button { startWaiting(replace: true) } label: {
                    Label("Replace tag", systemImage: "arrow.triangle.2.circlepath").frame(minHeight: Hub.touch)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) { confirmRemove = .some(nil) } label: {
                    Label(garment.uids.count > 1 ? "Remove tags" : "Remove tag", systemImage: "tag.slash").frame(minHeight: Hub.touch)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("remove-tag")
            }
        }
    }

    private func waitingCard(until: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(until.timeIntervalSince(context.date)))
            VStack(alignment: .leading, spacing: 8) {
                Label(waitingReplace ? "Waiting for the new tag…" : "Waiting for the tag…", systemImage: "dot.radiowaves.left.and.right")
                    .font(.headline).foregroundStyle(Hub.accent)
                Text("Tap it at any station, or press Scan below and hold it near the top of your iPhone. \(left / 60):\(String(format: "%02d", left % 60)) left.")
                    .font(.subheadline).foregroundStyle(Hub.muted)
                Button("Cancel") {
                    waitingUntil = nil
                    Task { _ = await model.call(.attachCancel(garment.id)) }
                }
                .buttonStyle(.bordered)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.accentTint, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("waiting-for-tag")
        }
    }

    private func startWaiting(replace: Bool) {
        Task {
            guard let result = await model.call(.attachTag(garment.id, replace: replace)) else { return }
            waitingReplace = replace
            waitingUntil = HADate.parse(result["waiting_until"]?.stringValue) ?? Date().addingTimeInterval(120)
        }
    }

    private func attachTyped() {
        guard let uid = TagUID.normalize(typedUID) else {
            typedError = "A tag ID is 8, 14 or 20 hex characters, like 04A1B2C3D4E5F6."
            return
        }
        if let other = model.store.garment(uid: uid), other.id != garment.id {
            typedError = "That tag is on \(other.name). Use Move tag here to move it."
            return
        }
        typedError = nil
        typedUID = ""
        model.perform(.attachTag(garment.id, uid: uid), label: "attaching a tag to \(garment.name)")
    }
}

/// "Move tag here": pick the garment that has the tag (by name, photo, owner,
/// type), then confirm once. A tap never moves a tag by itself.
struct MoveTagPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: Garment
    @State private var search = ""
    @State private var source: Garment?
    @State private var chosenUID: String?

    var body: some View {
        let words = search.lowercased().split(separator: " ")
        let tagged = model.store.activeGarments.filter { g in
            guard g.isTagged, g.id != target.id, model.permissions.canManageTags(g) || model.permissions.isAdmin else { return false }
            let text = "\(g.name) \(model.store.personName(g.owner)) \(g.description?.values("type").joined(separator: " ") ?? "")".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        List(tagged.prefix(80)) { g in
            Button {
                source = g
                chosenUID = g.uids.count == 1 ? g.uids[0] : nil
            } label: {
                HStack(spacing: 12) {
                    GarmentPhoto(garment: g).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.name).foregroundStyle(Hub.ink)
                        Text([model.store.personName(g.owner), g.description?.values("type").first?.capitalized]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                    Spacer()
                    Text("\(g.uids.count) tag\(g.uids.count == 1 ? "" : "s")").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            .accessibilityHint("Moves its tag to \(target.name) after you confirm")
        }
        .searchable(text: $search, prompt: "Which garment has the tag?")
        .navigationTitle("Move tag to \(target.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        // Several tags: pick one. One tag: straight to the confirm.
        .confirmationDialog("Which tag?", isPresented: Binding(get: { source != nil && chosenUID == nil },
                                                              set: { if !$0, chosenUID == nil { source = nil } }),
                            titleVisibility: .visible) {
            ForEach(source?.uids ?? [], id: \.self) { uid in
                Button(TagUID.display(uid)) { chosenUID = uid }
            }
        }
        .alert(confirmTitle, isPresented: Binding(get: { source != nil && chosenUID != nil },
                                                  set: { if !$0 { source = nil; chosenUID = nil } })) {
            Button("Move tag") {
                if let source, let uid = chosenUID {
                    model.perform(.attachTag(target.id, uid: uid, move: true), label: "moving a tag from \(source.name) to \(target.name)")
                }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(source.map { $0.uids.count == 1 ? "\($0.name) will have no tag." : "\($0.name) keeps its other tags." } ?? "")
        }
    }

    private var confirmTitle: String {
        guard let source else { return "" }
        return "Move the tag from \(source.name) to \(target.name)?"
    }
}

/// After scanning an unknown tag: "New garment" or "Link to an untagged garment…",
/// likeliest first (the server's `unknown/link_candidates`, else the cache).
struct UnknownTagSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let uid: String
    @State private var candidates: [Garment] = []
    @State private var loading = true

    var body: some View {
        List {
            Section {
                Label(TagUID.display(uid), systemImage: "tag").font(.body.monospaced())
                if model.permissions.canUseAddFlow {
                    Button {
                        dismiss()
                        if model.permissions.canCreateGarments { model.router.add(uid: uid) } else { model.router.add(uid: nil) }
                    } label: {
                        Label("New garment", systemImage: "plus.circle").frame(minHeight: Hub.touch)
                    }
                    .accessibilityIdentifier("unknown-new-garment")
                }
            } header: { Text("New tag") }
            Section {
                if loading { ProgressView() }
                if !loading, candidates.isEmpty {
                    Text("No garments without a tag.").foregroundStyle(Hub.muted)
                }
                ForEach(candidates) { g in
                    Button {
                        model.perform(.attachTag(g.id, uid: uid), label: "attaching the tag to \(g.name)")
                        model.store.addBanner(Banner(kind: .info, message: "Tag attached to \(g.name)"))
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            GarmentPhoto(garment: g).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading) {
                                Text(g.name).foregroundStyle(Hub.ink)
                                Text(model.store.personName(g.owner)).font(.footnote).foregroundStyle(Hub.muted)
                            }
                        }
                    }
                    .accessibilityIdentifier("link-\(g.id)")
                }
            } header: { Text("Link to an untagged garment") }
        }
        .navigationTitle("Unknown tag")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task { await load() }
        .accessibilityIdentifier("unknown-tag-sheet")
    }

    private func load() async {
        defer { loading = false }
        if let result = await model.engine?.callQuietly(.linkCandidates(uid: uid)),
           let list = result["garments"]?.arrayValue?.compactMap({ try? $0.decode(Garment.self) }) {
            candidates = list
            return
        }
        // Offline: untagged garments from the cache, mine first, newest first.
        let owner = model.permissions.owner
        candidates = model.store.activeGarments.filter { !$0.isTagged }
            .sorted { a, b in (a.owner == owner) != (b.owner == owner) ? a.owner == owner : a.created > b.created }
    }
}
