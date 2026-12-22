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

/// Quick actions on the garment screen, as one compact block of tiles: Wore it
/// (10 s Undo), Standby pile, and where it can go next. A place it is already in
/// isn't offered: the location at the top of the page says where it is.
struct GarmentQuickActions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let garment: Garment

    var body: some View {
        let p = model.permissions
        let canWear = p.canWear(garment)
        let standby = p.canStandby(garment)  // v0.3.20 (standby_manual)
        let places = self.places
        let count = (canWear ? 1 : 0) + (standby ? 1 : 0) + places.count
        if count > 0 || !p.hasWearLog || garment.isOut {
            HubCard(padding: Hub.Space.s3) {
                VStack(alignment: .leading, spacing: 10) {
                    if count > 0 {
                        ActionTileGrid(stacked: typeSize.isAccessibilitySize) {
                            if canWear {
                                Button { model.wore(garment) } label: { ActionTileLabel("Wore it", symbol: "figure.walk") }
                                    .buttonStyle(ActionTileStyle(prominent: true))
                                    .accessibilityIdentifier("wore-it")
                            }
                            // v0.3.20: on the standby pile by hand (tagged or not).
                            if standby {
                                Button {
                                    model.perform(.standby(garment.id), label: "\(garment.name) on the standby pile")
                                } label: { ActionTileLabel("Standby pile", symbol: Hub.Icon.flowStandby) }
                                    .buttonStyle(ActionTileStyle())
                                    .accessibilityIdentifier("standby")
                            }
                            ForEach(places) { place in tile(place) }
                        }
                    }
                    if p.hasWearLog {
                        Text(garment.wearLine(currency: model.store.meta.wardrobe.currency))
                            .font(.subheadline).foregroundStyle(Hub.muted)
                            .accessibilityIdentifier("wear-stats")
                    } else {
                        NeedsVersionNote(feature: "Wore it", capability: Capability.wearLog)
                    }
                    OutRow(garment: garment)
                    FitScoreRow(garment: garment)
                    if p.hasWearLog, !p.hasWearTracking, p.isAdmin {
                        NeedsLaundryHubNote(feature: "Wearing and the pile", capability: Capability.wearTracking)
                    }
                    if !garment.isTagged, let confidence = garment.stateConfidence, confidence < 0.6 {
                        Text("Set by hand \(Format.ago(garment.stateUpdated)); it may have changed since.")
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
            }
        }
        FitCard(garment: garment)
        RetireCard(garment: garment, showOpen: false)
    }

    // MARK: Where it can go

    /// A tile that moves the garment, or a menu of closets when there are several.
    private struct Place: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var choices: [Place] = []
        var move: @MainActor () -> Void = {}
    }

    @ViewBuilder private func tile(_ place: Place) -> some View {
        if place.choices.isEmpty {
            Button(action: place.move) { ActionTileLabel(place.title, symbol: place.symbol) }
                .buttonStyle(ActionTileStyle())
                .accessibilityIdentifier(place.id)
        } else {
            Menu {
                ForEach(place.choices) { choice in
                    Button(choice.title, systemImage: choice.symbol, action: choice.move)
                        .accessibilityIdentifier(choice.id)
                }
            } label: { ActionTileLabel(place.title, symbol: place.symbol) }
                .buttonStyle(ActionTileStyle())
                .accessibilityIdentifier(place.id)
        }
    }

    private var places: [Place] {
        let p = model.permissions
        let g = garment
        let manual = !g.isTagged && p.canManageTags(g)
        guard manual || (g.isTagged && p.canMove(g)) else { return [] }
        // Out: the row below already has Back to closet / To laundry.
        let outRow = p.canPileAction(g)
        var out: [Place] = []

        var closets = closetPlaces(manual: manual)
        if closets.count > 1 {
            closets = [Place(id: "put-away", title: "Put away", symbol: "cabinet", choices: closets)]
        } else if outRow {
            closets = []
        }
        out += closets

        if manual {
            if g.garmentState != .inWash, !outRow {
                out.append(Place(id: "to-laundry", title: "To laundry", symbol: "basket") {
                    model.perform(.manualState(g.id, "to_laundry"), label: "\(g.name) to laundry")
                })
            }
        } else {
            if g.locationKey != .inWash, !outRow {
                out.append(Place(id: "move-wash", title: "Into \(model.store.zoneName(g.washBin))", symbol: "washer") {
                    moveTagged("in_wash:\(g.washBin)", LocationKey.inWash.rawValue)
                })
            }
            if g.locationKey != .drying {
                out.append(Place(id: "move-drying", title: model.store.zoneName(g.dryType), symbol: "wind") {
                    moveTagged("drying:\(g.dryType)", LocationKey.drying.rawValue)
                })
            }
        }
        return out
    }

    /// The owner's closet (every closet without one), minus the one it's in.
    private func closetPlaces(manual: Bool) -> [Place] {
        let g = garment
        let clean = g.garmentState == .putAway && g.location == nil
        if manual, !model.permissions.hasManageClosets {  // before v0.3.19: no closet by hand
            return clean ? [] : [cleanPlace("Clean")]
        }
        let choices = model.store.closetChoices(for: g)
        var out = choices.filter { !(g.garmentState == .putAway && g.location == $0.id) }.map { closet in
            Place(id: "move-\(closet.id)", title: closet.name, symbol: "cabinet") {
                if manual {
                    model.perform(.manualState(g.id, "put_away", closet: closet.id), label: "moving \(g.name) to \(closet.name)")
                } else {
                    moveTagged("put_away:\(closet.id)", closet.id)
                }
            }
        }
        // Clean goes to the owner's closet when they have one (Heather, v0.3.21).
        let owned = g.owner.map { owner in choices.contains { $0.people.contains(owner) } } ?? false
        if manual, !owned, !clean { out.append(cleanPlace("Clean, not put away")) }
        return out
    }

    private func cleanPlace(_ title: String) -> Place {
        Place(id: "mark-clean", title: title, symbol: "sparkles") {
            model.perform(.manualState(garment.id, "put_away"), label: "\(garment.name) clean")
        }
    }

    /// Admins: `garment/set_location` (a manual move). Members: a phone-tap action.
    private func moveTagged(_ action: String, _ location: String) {
        if model.permissions.canSetLocation(garment) {
            model.perform(.setLocation(garment.id, location), label: "moving \(garment.name)")
        } else if let uid = garment.uids.first {
            model.engine?.applyTap(uid: uid, action: TapAction(id: action))
        }
    }
}

// MARK: Action tiles

/// Icon over a short label; up to two lines so closet names fit. Laid out from the
/// top at a fixed icon height, so a row's icons line up when only some labels wrap.
struct ActionTileLabel: View {
    @ScaledMetric(relativeTo: .body) private var iconHeight: CGFloat = 22
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.body).frame(height: iconHeight).accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold))
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 4).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ActionTileStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? Hub.onAccent : Hub.accentPressed)
            .background(prominent ? Hub.accent : Hub.accentTint, in: RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Equal-width tiles: one row for up to four, else rows of three. One per row
/// at the accessibility text sizes. A row's tiles share the tallest one's height.
struct ActionTileGrid: Layout {
    var spacing: CGFloat = 8
    var stacked = false

    private func columns(_ count: Int) -> Int { stacked ? 1 : count <= 4 ? max(count, 1) : 3 }

    private func tileWidth(_ width: CGFloat, _ columns: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    private func rowHeights(_ subviews: Subviews, columns: Int, tile: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: tile, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let columns = columns(subviews.count)
        let heights = rowHeights(subviews, columns: columns, tile: tileWidth(width, columns))
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(subviews.count)
        let tile = tileWidth(bounds.width, columns)
        let heights = rowHeights(subviews, columns: columns, tile: tile)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (tile + spacing), y: y),
                                      proposal: ProposedViewSize(width: tile, height: height))
            }
            y += height + spacing
        }
    }
}

/// Tags on the garment screen: list, Attach (next tap at a station or the Scan
/// button), Move tag here, Replace, Remove, and typing a tag ID (advanced).
/// The phone only ever reads tags.
struct GarmentTagSection: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var movingTag = false
    @State private var confirmRemove: String??
    @State private var typedUID = ""
    @State private var typedError: String?
    /// The server's "Alex is linking a tag — try again in 90s" (v0.3.0 `link_busy`).
    @State private var refusal: String?

    var body: some View {
        let p = model.permissions
        let manage = p.canManageTags(garment)
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Tag")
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
                    if let session = model.attachSession(for: garment.id) {
                        waitingCard(session)
                    } else {
                        if let other = model.otherAttachSession(excluding: garment.id) {
                            Text("Waiting for \(other.by ?? "someone") to tap a tag on another garment.")
                                .font(.footnote).foregroundStyle(Hub.muted)
                                .accessibilityIdentifier("link-busy-other")
                        }
                        if let refusal {
                            Label(refusal, systemImage: "hourglass")
                                .font(.subheadline).foregroundStyle(Hub.warn)
                                .accessibilityIdentifier("link-busy")
                        }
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
        .onChange(of: garment.uids) { model.attachFinished(garment.id) }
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
            Button { Task { refusal = await model.startAttach(garment, replace: false) } } label: {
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
                Button { Task { refusal = await model.startAttach(garment, replace: true) } } label: {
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

    /// Only an unknown tag links; tapping a known tag does its normal action.
    private func waitingCard(_ session: AppModel.AttachSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(session.until.timeIntervalSince(context.date)))
            VStack(alignment: .leading, spacing: 8) {
                // detail.js: "Waiting for a tap (Heather)…".
                Label("Waiting for a \(session.replace ? "new tag" : "tap")\(session.by.map { " (\($0))" } ?? "")…",
                      systemImage: "dot.radiowaves.left.and.right")
                    .font(.headline).foregroundStyle(Hub.accent)
                Text("Tap the tag on any station, or press Scan below and hold it near the top of your iPhone. \(left / 60):\(String(format: "%02d", left % 60)) left. A tag that's already on a garment won't be moved.")
                    .font(.subheadline).foregroundStyle(Hub.muted)
                Button("Cancel") { model.cancelAttach(garment.id) }
                    .buttonStyle(.bordered)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.accentTint, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("waiting-for-tag")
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
