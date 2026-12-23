import PhotosUI
import SwiftUI

/// Garment detail (detail.js).
struct GarmentDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garmentID: String
    @State private var editor: DetailEditor?
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var confirmDelete = false
    @State private var describing = false
    @State private var page = 0
    @State private var refreshing = false
    @State private var returning = false

    var body: some View {
        if let garment = model.store.garment(garmentID) {
            content(garment)
        } else {
            ContentUnavailableView("Garment not found", systemImage: "tshirt", description: Text("It may have been deleted on Home Assistant."))
        }
    }

    @ViewBuilder private func content(_ g: Garment) -> some View {
        let p = model.permissions
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s4) {
                location(g)
                carousel(g)
                header(g)
                // v0.3.7: "Darks · Hang rod — right?" while care is a suggestion.
                CareCard(garment: g)
                // components.md "Garment page section order".
                GarmentQuickActions(garment: g)
                LifecycleSection(garment: g)
                if model.store.wardrobeEnabled { description(g) }
                details(g)
                if model.store.wardrobeEnabled {
                    purchase(g)
                    StorePageSection(garment: g)
                }
                GarmentTagSection(garment: g)
                recentTaps(g)
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle(g.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if p.canEditField("name", of: g) { Button("Edit", systemImage: "pencil") { editor = .basics } }
                    // 1.18 (Heather 2026-12-23): Active / Stored / … is set rarely, so it lives here.
                    if model.store.wardrobeEnabled, p.canChangeLifecycle(g) || p.canReturn(g) {
                        StatusMenu(garment: g) { returning = true }
                    }
                    if p.canDelete { Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true } }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                .accessibilityIdentifier("detail-menu")
            }
        }
        .sheet(isPresented: $returning) {
            NavigationStack { ReturnedItSheet(garment: g) }
                .presentationDetents([.large])
        }
        .sheet(item: $editor) { editor in
            NavigationStack { DetailEditorView(garment: g, editor: editor) }
                .presentationDetents([.large])
                // 1.18: the review's long picker form keeps its chips clear of Scan, as the review does.
                .scanButton(band: editor == .structured)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in _ = model.addPhoto(data, to: g) }.ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { _ = model.addPhoto(data, to: g) }
                photoItem = nil
            }
        }
        .confirmationDialog("Delete \(g.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.perform(.deleteGarment(g.id), label: "deleting \(g.name)")
                dismiss()
            }
        } message: { Text("Its tag becomes unknown again. This can't be undone.") }
    }

    // MARK: Photos

    @ViewBuilder private func carousel(_ g: Garment) -> some View {
        let photos = g.photoURLs ?? []
        let canEdit = model.permissions.canEditField("photos", of: g)
        VStack(spacing: 8) {
            ZStack {
                if photos.isEmpty {
                    GarmentPhoto(garment: g)
                } else {
                    TabView(selection: $page) {
                        ForEach(Array(photos.enumerated()), id: \.element.name) { index, photo in
                            GarmentPhoto(garment: g, photo: photo, full: true).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Hub.radiusCard))
            .accessibilityElement()
            .accessibilityLabel(photos.isEmpty ? "No photo" : "Photo \(min(page, photos.count - 1) + 1) of \(photos.count)")

            if canEdit {
                HStack {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Library", systemImage: "photo.on.rectangle")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                    }
                    Spacer()
                    if photos.indices.contains(page) {
                        let photo = photos[page]
                        if page > 0 {
                            Button {
                                var order = g.photos.filter { $0 != photo.name }
                                order.insert(photo.name, at: 0)
                                model.perform(.reorderPhotos(g.id, order), label: "reordering photos of \(g.name)")
                                page = 0
                            } label: { Label("Make cover", systemImage: "star") }
                        }
                        Button(role: .destructive) {
                            model.perform(.removePhoto(g.id, photo.name), label: "deleting a photo of \(g.name)")
                            page = max(0, page - 1)
                        } label: { Label("Delete photo", systemImage: "trash") }
                    }
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .buttonStyle(.bordered)
                .disabled(photos.count >= model.store.meta.wardrobe.photoLimit && false)
            }
        }
    }

    // MARK: Header

    /// Where it is now, above everything else (and only here).
    private func location(_ g: Garment) -> some View {
        let zone = g.garmentState == .inWash ? model.store.zoneName(g.washBin) : g.garmentState == .drying ? model.store.zoneName(g.dryType) : nil
        return HStack(spacing: 8) {
            StateChip(g, zoneName: zone).accessibilityIdentifier("location")
            // The chip already says "Wearing" / "Out", except on a missing garment.
            if g.missing { OutBadge(garment: g) }
            if !g.isTagged, model.permissions.hasUntagged { NoTagBadge() }
            // 1.18: status is set from the ⋯ menu; one that isn't Active shows here.
            if model.store.wardrobeEnabled, !g.isActive, let life = Lifecycle(rawValue: g.lifecycle) {
                Text(life.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Hub.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Hub.borderStrong))
                    .accessibilityLabel("Status: \(life.label)")
                    .accessibilityIdentifier("lifecycle-badge")
            }
        }
    }

    private func header(_ g: Garment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(g.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            HStack(spacing: 16) {
                let done = g.v3.careDone
                if let bin = model.store.zone(g.washBin) {
                    Label { Text(bin.name + (done.washBin ? "" : " (suggested)")) } icon: { ZoneDot(bin.color, size: 12) }
                }
                if let dry = model.store.zone(g.dryType) {
                    Label(dry.name + (done.dryType ? "" : " (suggested)"), systemImage: "wind")
                }
                if g.owner != nil { Label(model.store.personName(g.owner), systemImage: "person") }
            }
            .font(.subheadline).foregroundStyle(Hub.muted)
            careIcons(g)
            if !g.notes.isEmpty { Text(g.notes).font(.body) }
        }
    }

    /// 1.18: the care label's symbols near the top (Heather 2026-12-21).
    @ViewBuilder private func careIcons(_ g: Garment) -> some View {
        let codes = g.v3.labelDetails?.careSymbols ?? []
        if !codes.isEmpty, let vocab = model.store.meta.reviewVocabulary {
            let words = codes.map { code in vocab.care.symbols.first { $0.code == code }?.label ?? code }
            HStack(spacing: 6) {
                ForEach(codes, id: \.self) { CareGlyph(code: $0, size: 26).frame(width: 26, height: 26) }
            }
            .foregroundStyle(Hub.ink)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Care: \(words.joined(separator: ", "))")
            .accessibilityIdentifier("care-icons")
        }
    }

    // MARK: Description

    @ViewBuilder private func description(_ g: Garment) -> some View {
        let p = model.permissions
        let canEdit = p.canEditField("description", of: g)
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Description")
                    if g.needsReview { Text("Needs review").font(.caption.weight(.semibold)).foregroundStyle(Hub.warn) }
                    Spacer()
                }
                if let summary = g.description?.summary { Text(summary).font(.body) }
                FlowLayout {
                    ForEach(Taxonomy.detailFields.filter { $0 != "summary" }, id: \.self) { field in
                        let values = g.description?.values(field) ?? []
                        Button { if canEdit { editor = Self.reviewFields.contains(field) && p.canEditStructured(g) ? .structured : .field(field) } } label: {
                            HStack(spacing: 4) {
                                if g.isLocked(field) { Image(systemName: "lock.fill").font(.caption2).accessibilityLabel("Locked") }
                                Text(Taxonomy.fieldLabel(field)).foregroundStyle(Hub.muted)
                                Text(values.isEmpty ? "—" : values.map { Taxonomy.valueLabel(field, $0) }.joined(separator: ", "))
                                    .foregroundStyle(Hub.ink)
                                if field == "colors", let colors = g.description?.colors {
                                    ForEach(colors, id: \.name) { Circle().fill(Color(hexString: $0.hex)).frame(width: 10, height: 10) }
                                }
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 10).frame(minHeight: 34)
                            .background(lowConfidence(g, field) ? Hub.warnTint : Hub.accentTint.opacity(0.6), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(Taxonomy.fieldLabel(field)): \(values.isEmpty ? "not set" : values.joined(separator: ", "))\(g.isLocked(field) ? ", locked" : "")")
                        .accessibilityHint(canEdit ? "Edit" : "")
                        .accessibilityIdentifier("detail-field-\(field)")
                    }
                }
                if p.canEditStructured(g) {
                    Button("Edit details", systemImage: "slider.horizontal.3") { editor = .structured }
                        .font(.subheadline)
                        .accessibilityIdentifier("edit-structured")
                }
                if canEdit { Button("Edit summary") { editor = .field("summary") }.font(.subheadline) }
                if p.canDescribe {
                    Button {
                        Task {
                            describing = true
                            await model.call(.describe(g.id), timeout: .seconds(120))
                            describing = false
                        }
                    } label: {
                        Label(describing ? "Describing…" : (g.descriptionModel == nil ? "Describe from photos" : "Re-describe"), systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                    .disabled(describing || g.photos.isEmpty)
                    Text("Locked values stay as you set them.").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
        }
    }

    /// 1.18: description fields the review's pickers hold (they open the pickers).
    static let reviewFields: Set<String> = [
        "type", "colors", "pattern", "sleeve_length", "neckline", "length", "fit", "rise", "material", "warmth",
    ]

    private func lowConfidence(_ g: Garment, _ field: String) -> Bool {
        guard !g.isLocked(field), let c = g.descriptionConfidence[field] else { return false }
        return c < model.store.taxonomy.reviewConfidence
    }

    // MARK: Details

    private func details(_ g: Garment) -> some View {
        let p = model.permissions
        let workLabel = model.store.workLabel(for: g.owner)
        return HubCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Size and wear")
                row("Size", [g.size?.label, g.size?.system.map { "(\($0))" }, g.size?.cut.flatMap { $0 == "regular" || $0 == "n/a" ? nil : $0 }]
                    .compactMap { $0 }.joined(separator: " "),
                    edit: p.canEditStructured(g) ? .structured : p.canEditField("size", of: g) ? .size : nil)
                if model.store.wardrobeEnabled {
                    row("Wear for", Taxonomy.wearForLabel(g.wearFor, workLabel: workLabel), edit: p.canEditField("wear_for", of: g) ? .wearFor : nil)
                    if p.canEditField("uniform", of: g) {
                        Toggle("Uniform", isOn: Binding(get: { g.uniform }, set: {
                            model.perform(.wardrobe(g.id, ["uniform": .bool($0)]), label: "your edit to \(g.name)")
                        }))
                    } else if g.uniform {
                        row("Uniform", "Yes", edit: nil)
                    }
                    if let brand = g.brand { row("Brand", brand, edit: p.canEditField("brand", of: g) ? .purchase : nil) }
                }
            }
        }
    }

    @ViewBuilder private func purchase(_ g: Garment) -> some View {
        let p = model.permissions
        if g.purchase?.isEmpty == false || p.canEditField("purchase", of: g) || g.v3.care != nil {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        SectionLabel("Purchase & fit")
                        Spacer()
                        if p.canEditField("purchase", of: g) { Button("Edit") { editor = .purchase }.font(.subheadline) }
                    }
                    if let purchase = g.purchase, !purchase.isEmpty {
                        if let store = purchase.store { row("Store", store, edit: nil) }
                        if let date = purchase.purchasedOn { row("Bought", date, edit: nil) }
                        if let price = Format.money(purchase.price, purchase.currency ?? model.store.meta.wardrobe.currency) { row("Price", price, edit: nil) }
                        if let order = purchase.orderRef { row("Order", order, edit: nil) }
                        if let link = purchase.productURL, let url = URL(string: link) { Link("Product page", destination: url).font(.subheadline) }
                    } else {
                        Text("No purchase details").font(.subheadline).foregroundStyle(Hub.muted)
                    }
                    if let care = g.v3.care, !care.isEmpty { row("Care", care, edit: nil) }
                    if p.canRefreshFromLink(g) {
                        Button(refreshing ? "Reading…" : "Refresh from link") {
                            refreshing = true
                            Task {
                                _ = await model.refreshFromLink(g)
                                refreshing = false
                            }
                        }
                        .buttonStyle(.small)
                        .disabled(refreshing)
                        .accessibilityIdentifier("refresh-from-link")
                    }
                }
            }
        }
    }

    @ViewBuilder private func recentTaps(_ g: Garment) -> some View {
        if !g.recentTaps.isEmpty {
            HubCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Recent taps")
                    ForEach(Array(g.recentTaps.reversed().enumerated()), id: \.offset) { _, tap in
                        HStack {
                            Image(systemName: TapAction(id: tap.event).symbol).foregroundStyle(Hub.accent).frame(width: 24)
                            VStack(alignment: .leading) {
                                Text(Self.eventLabel(tap.event))
                                Text(Station.label(tap.station)).font(.footnote).foregroundStyle(Hub.muted)
                            }
                            Spacer()
                            Text(Format.ago(tap.time)).font(.footnote).foregroundStyle(Hub.muted)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// detail.js `EVENT_LABEL`.
    static func eventLabel(_ event: String) -> String {
        switch event {
        case "in_wash": "Into the wash"
        case "drying": "To drying"
        case "put_away": "Put away"
        case "unknown": "Tapped"
        case "wearing": "Taken out"
        case "pile": "On the pile"
        case "wore": "Wore it"
        default: event.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func row(_ label: String, _ value: String, edit: DetailEditor?) -> some View {
        HStack {
            Text(label).foregroundStyle(Hub.muted)
            Spacer()
            Text(value.isEmpty ? "—" : value).multilineTextAlignment(.trailing)
            if let edit {
                Button { editor = edit } label: { Image(systemName: "pencil") }.accessibilityLabel("Edit \(label)")
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Camera capture (UIImagePickerController; SwiftUI has no camera view).
struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.92) {
                parent.onImage(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
