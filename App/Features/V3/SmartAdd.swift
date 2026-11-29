import PhotosUI
import SwiftUI

/// "Or add from a link or photos" (add.js `smartAdd`, v0.3.4): a link from the
/// clipboard or typed, a screenshot when the store blocks reading, photos first
/// (front + label + care tag), or up to 20 photos as drafts reviewed one by one.
/// The preview is the server's; nothing is saved until "Add garment".
struct SmartAddCard: View {
    @Environment(AppModel.self) private var model
    /// The Add sheet closes once a garment is saved from here.
    var onSaved: (Garment) -> Void
    /// Something typed here counts for "Discard this garment?".
    @Binding var hasInput: Bool
    @State private var link = ""
    @State private var busy: String?
    @State private var preview: SmartPreview?
    @State private var needsShot: String?
    @State private var error: String?
    @State private var clipboardHasLink = false
    @State private var clipboardDismissed = false
    @State private var photoFirst: [PhotosPickerItem] = []
    @State private var bulk: [PhotosPickerItem] = []
    @State private var screenshot: PhotosPickerItem?

    var body: some View {
        let p = model.permissions
        if p.canSmartAdd {
            VStack(alignment: .leading, spacing: Hub.Space.s3) {
                if clipboardHasLink, !clipboardDismissed, link.isEmpty, preview == nil {
                    clipboardCard
                }
                HubCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Or add from a link or photos").font(.headline)
                        HStack {
                            TextField("Paste a link to the product", text: $link)
                                .keyboardType(.URL).textContentType(.URL)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { read(link) }
                                .accessibilityIdentifier("smart-link")
                            Button("Read") { read(link) }
                                .buttonStyle(.small)
                                .disabled(busy != nil || Self.url(from: link) == nil)
                                .accessibilityIdentifier("smart-read")
                        }
                        if let busy { Label(busy, systemImage: "hourglass").font(.subheadline).foregroundStyle(Hub.muted) }
                        FlowLayout {
                            PhotosPicker(selection: $photoFirst, maxSelectionCount: 3, matching: .images) {
                                Label("From photos", systemImage: Hub.Icon.camera)
                            }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("smart-from-photos")
                            PhotosPicker(selection: $bulk, maxSelectionCount: 20, matching: .images) {
                                Label("Add up to 20 photos", systemImage: Hub.Icon.photo)
                            }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("smart-bulk")
                            #if DEBUG
                            if ProcessInfo.processInfo.arguments.contains("-uiTestPhotos") {
                                Button("Sample photos") { Task { await fromPhotos([AddView.samplePhoto()]) } }
                                    .buttonStyle(.small).accessibilityIdentifier("smart-sample-photos")
                                Button("Sample bulk") { Task { await bulkAdd(Array(repeating: AddView.samplePhoto(), count: 3)) } }
                                    .buttonStyle(.small).accessibilityIdentifier("smart-sample-bulk")
                            }
                            #endif
                        }
                        Text("Photos of the garment and its label or care tag: the AI reads the brand, size, material and care. Label photos are read, then deleted.")
                            .font(.footnote).foregroundStyle(Hub.muted)
                        if let error { Text(error).font(.footnote).foregroundStyle(Hub.problem).accessibilityIdentifier("smart-error") }
                    }
                }
                if let needsShot {
                    HubCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(needsShot).font(.subheadline)
                            PhotosPicker(selection: $screenshot, matching: .screenshots) {
                                Label("Add a screenshot", systemImage: Hub.Icon.photo)
                            }
                            .buttonStyle(.smallProminent)
                            .accessibilityIdentifier("smart-screenshot")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("smart-needs-screenshot")
                }
                DraftsQueue()
            }
            .onAppear(perform: checkClipboard)
            .onChange(of: link) { _, new in hasInput = !new.isEmpty }
            .onChange(of: photoFirst) { _, items in
                guard !items.isEmpty else { return }
                Task { await fromPhotos(await load(items)); photoFirst = [] }
            }
            .onChange(of: bulk) { _, items in
                guard !items.isEmpty else { return }
                Task { await bulkAdd(await load(items)); bulk = [] }
            }
            .onChange(of: screenshot) { _, item in
                guard let item else { return }
                Task {
                    if let data = await load([item]).first { await readScreenshot(data) }
                    screenshot = nil
                }
            }
            .sheet(item: Binding(get: { preview.map(PreviewBox.init) }, set: { preview = $0?.preview })) { box in
                NavigationStack { SmartPreviewSheet(preview: box.preview) { garment in
                    preview = nil
                    link = ""
                    onSaved(garment)
                } }
                .presentationDetents([.large])
                .interactiveDismissDisabled()
            }
        } else if model.store.wardrobeEnabled, !p.hasSmartAdd {
            NeedsLaundryHubNote(feature: "Adding from a link or photos", capability: Capability.smartAdd)
        }
    }

    /// "Use link from clipboard?" with the system Paste button, so iOS doesn't
    /// ask for paste permission; the app only checks that a link is there.
    private var clipboardCard: some View {
        HubCard {
            HStack(spacing: 10) {
                Text("Use link from clipboard?").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                PasteButton(payloadType: URL.self) { urls in
                    guard let url = urls.first else { return }
                    Task { @MainActor in
                        link = url.absoluteString
                        read(link)
                    }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("smart-paste")
                Button("No") { clipboardDismissed = true }.font(.subheadline.weight(.semibold))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smart-clipboard")
    }

    private func checkClipboard() {
        clipboardHasLink = UIPasteboard.general.hasURLs
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestClipboard") { clipboardHasLink = true }
        #endif
        // A link shared to "Add to Laundry Hub" that couldn't finish there.
        if let shared = model.takeSharedLinks().last, link.isEmpty {
            link = shared
            read(shared)
        }
    }

    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.contains(".") == true else { return nil }
        return url
    }

    private func read(_ text: String) {
        guard let url = Self.url(from: text) else { error = "That doesn't look like a link to a product page."; return }
        Task {
            busy = "Reading the store page…"
            error = nil
            needsShot = nil
            defer { busy = nil }
            switch await model.smartCall(.importPreview(url: url.absoluteString, owner: defaultOwner)) {
            case .success(let json): show(json)
            case .failure(.needsScreenshot(let message)): needsShot = message
            case .failure(let other): error = other.message
            }
        }
    }

    private func readScreenshot(_ data: Data) async {
        guard let jpeg = PhotoProcessor.jpeg(from: data) else { error = "That photo couldn't be read."; return }
        busy = "Reading the screenshot…"
        defer { busy = nil }
        switch await model.smartCall(.importScreenshot(jpeg: jpeg, url: Self.url(from: link)?.absoluteString, owner: defaultOwner)) {
        case .success(let json): needsShot = nil; show(json)
        case .failure(let failure): error = failure.message
        }
    }

    private func fromPhotos(_ photos: [Data]) async {
        let jpegs = photos.compactMap { PhotoProcessor.jpeg(from: $0) }
        guard !jpegs.isEmpty else { return }
        busy = "Reading the photos…"
        defer { busy = nil }
        switch await model.smartCall(.fromPhotos(jpegs, owner: defaultOwner)) {
        case .success(let json): show(json)
        case .failure(let failure): error = failure.message
        }
    }

    private func bulkAdd(_ photos: [Data]) async {
        let jpegs = photos.prefix(20).compactMap { PhotoProcessor.jpeg(from: $0) }
        guard !jpegs.isEmpty else { return }
        busy = "Making \(jpegs.count) draft\(jpegs.count == 1 ? "" : "s")…"
        defer { busy = nil }
        switch await model.smartCall(.drafts("create", photos: jpegs, owner: defaultOwner)) {
        case .success: model.showToast("\(jpegs.count) draft\(jpegs.count == 1 ? "" : "s") to review")
        case .failure(let failure): error = failure.message
        }
    }

    private func show(_ json: JSONValue) {
        guard let decoded = try? json.decode(SmartPreview.self) else { error = "Home Assistant's answer couldn't be read."; return }
        preview = decoded
    }

    /// Members add for themselves (the server forces it); admins get the server's default.
    private var defaultOwner: String? { nil }

    private func load(_ items: [PhotosPickerItem]) async -> [Data] {
        var out: [Data] = []
        for item in items { if let data = try? await item.loadTransferable(type: Data.self) { out.append(data) } }
        return out
    }
}

struct PreviewBox: Identifiable {
    let preview: SmartPreview
    var id: String { preview.token }
}

/// The preview in a sheet: the shared form, saved with `import/save`.
struct SmartPreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let preview: SmartPreview
    var garmentID: String?
    var onSaved: (Garment) -> Void

    var body: some View {
        let brand = preview.brand
        let notes = model.store.meta.tryons.values.flatMap { $0.notes(forBrand: brand) }
        SmartPreviewForm(
            preview: preview, persons: model.store.meta.persons, canChooseOwner: model.permissions.isAdmin, sizeNotes: notes,
            currency: preview.purchase?.currency ?? model.store.meta.wardrobe.currency,
            resolveImage: { path in
                if path.hasPrefix("http") { return URL(string: path) }
                guard let base = model.serverRoute?.active else { return nil }
                return URL(string: path, relativeTo: base)?.absoluteURL
            },
            save: { result in
                switch await model.smartCall(.importSave(token: preview.token, garment: garmentID, owner: result.owner,
                                                         edits: result.edits, images: result.images)) {
                case .success(let json):
                    guard let garment = try? json.decode(Garment.self) else { return "Saved, but the answer couldn't be read." }
                    model.store.upsert(garment)
                    onSaved(garment)
                    return nil
                case .failure(let failure):
                    return failure.message
                }
            },
            cancel: { dismiss() }
        )
    }
}

/// "Drafts to review · N" (add.js `draftsQueue`): one draft at a time. Swipe
/// right to keep, left to discard, or use the buttons. Drafts appear nowhere
/// else until kept.
struct DraftsQueue: View {
    @Environment(AppModel.self) private var model
    @State private var offset: CGSize = .zero
    @State private var editing: Garment?
    /// Admins: one person's drafts (v0.3.5 `owner`), or everyone's.
    @State private var person: String?

    var body: some View {
        let all = model.store.meta.drafts.sorted { ($0.v3.draft?.created ?? $0.created) < ($1.v3.draft?.created ?? $1.created) }
        let people = Array(Set(all.compactMap(\.owner))).sorted()
        let drafts = person.map { p in all.filter { $0.owner == p } } ?? all
        if let draft = drafts.first, model.permissions.canSmartAdd {
            HubCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Drafts to review · \(drafts.count)").font(.headline).accessibilityIdentifier("drafts-count")
                    if model.permissions.isAdmin, people.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                Chip(label: "Everyone", isOn: person == nil, clears: false) { person = nil }
                                ForEach(people, id: \.self) { p in
                                    Chip(label: model.store.personName(p), isOn: person == p, clears: false) { person = p }
                                }
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        GarmentPhoto(garment: draft).frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(draft.name).font(.headline)
                            Text([draft.brand, draft.size?.label, draft.description?.colors?.map(\.name).joined(separator: ", ")]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(Hub.muted)
                            if let read = draft.v3.draft?.readText {
                                Label(read, systemImage: Hub.Icon.sparkle).font(.footnote).foregroundStyle(Hub.accent)
                                    .accessibilityIdentifier("draft-read")
                            }
                            if let dup = draft.v3.draft?.duplicates, dup.count > 0 {
                                Text(dup.text).font(.footnote).foregroundStyle(Hub.warn).accessibilityIdentifier("draft-duplicates")
                            }
                            if model.permissions.isAdmin, people.count > 1, person == nil, draft.owner != nil {
                                Text(model.store.personName(draft.owner)).font(.footnote).foregroundStyle(Hub.muted)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(swipeTint, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                    .offset(x: offset.width)
                    .rotationEffect(.degrees(Double(offset.width) / 30))
                    .gesture(DragGesture()
                        .onChanged { offset = $0.translation }
                        .onEnded { value in
                            if value.translation.width > 110 { act(draft, keep: true) } else if value.translation.width < -110 {
                                act(draft, keep: false)
                            }
                            withAnimation(.spring) { offset = .zero }
                        })
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Keep") { act(draft, keep: true) }
                    .accessibilityAction(named: "Discard") { act(draft, keep: false) }
                    HStack {
                        Button("Keep") { act(draft, keep: true) }.buttonStyle(.smallProminent).accessibilityIdentifier("draft-keep")
                        Button("Edit") { editing = draft }.buttonStyle(.small).accessibilityIdentifier("draft-edit")
                        Button("Discard") { act(draft, keep: false) }.buttonStyle(.small).accessibilityIdentifier("draft-discard")
                    }
                    Text("Swipe right to keep, left to discard.").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            .task { await model.engine?.refreshDrafts() }
            .sheet(item: $editing) { draft in
                NavigationStack { DraftEditor(draft: draft) }.presentationDetents([.medium, .large])
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("drafts-queue")
        }
    }

    private var swipeTint: Color {
        offset.width > 40 ? Hub.ok.opacity(0.15) : offset.width < -40 ? Hub.problem.opacity(0.12) : .clear
    }

    private func act(_ draft: Garment, keep: Bool) {
        // Gone from the queue at once; the server's list replaces it.
        model.store.setDrafts(model.store.meta.drafts.filter { $0.id != draft.id })
        Task { await model.draftAction(draft, keep: keep) }
    }
}

/// Fix a draft before keeping it (v0.3.5 `keep` with `edits`, in one call).
/// Members can't change the owner; admins can.
struct DraftEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: Garment
    @State private var name = ""
    @State private var brand = ""
    @State private var size = ""
    @State private var color = ""
    @State private var bin = ""
    @State private var dry = ""
    @State private var owner: String?
    @State private var saving = false

    var body: some View {
        Form {
            if let read = draft.v3.draft?.readText {
                Section { Label(read, systemImage: Hub.Icon.sparkle).font(.footnote) }
            }
            Section {
                TextField("Name", text: $name).accessibilityIdentifier("draft-name")
                TextField("Brand", text: $brand)
                TextField("Size", text: $size)
                TextField("Colour", text: $color)
            }
            Section {
                Picker("Wash bin", selection: $bin) { ForEach(model.store.washBins) { Text($0.name).tag($0.id) } }
                Picker("Dry type", selection: $dry) { ForEach(model.store.dryTypes) { Text($0.name).tag($0.id) } }
                if model.permissions.isAdmin {
                    Picker("Owner", selection: $owner) {
                        ForEach(model.store.meta.persons) { Text($0.name).tag(Optional($0.entityID)) }
                    }
                }
            }
        }
        .navigationTitle("Edit draft")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            name = draft.name
            brand = draft.brand ?? ""
            size = draft.size?.label ?? ""
            color = draft.description?.colors?.map(\.name).joined(separator: ", ") ?? ""
            bin = draft.washBin
            dry = draft.dryType
            owner = draft.owner
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Keeping…" : "Keep") { keep() }.disabled(saving || name.isEmpty)
                    .accessibilityIdentifier("draft-edit-keep")
            }
        }
    }

    /// Only what changed goes in `edits`.
    private var edits: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        func put(_ key: String, _ new: String, _ old: String?) {
            if new != (old ?? "") { out[key] = new.isEmpty ? .null : .string(new) }
        }
        put("name", name, draft.name)
        put("brand", brand, draft.brand)
        put("size", size, draft.size?.label)
        put("color", color, draft.description?.colors?.map(\.name).joined(separator: ", "))
        put("wash_bin", bin, draft.washBin)
        put("dry_type", dry, draft.dryType)
        if model.permissions.isAdmin, owner != draft.owner, let owner { out["owner"] = .string(owner) }
        return out
    }

    private func keep() {
        saving = true
        Task {
            defer { saving = false }
            model.store.setDrafts(model.store.meta.drafts.filter { $0.id != draft.id })
            await model.draftAction(draft, keep: true, edits: edits)
            dismiss()
        }
    }
}
