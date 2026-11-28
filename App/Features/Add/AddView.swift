import NFC
import PhotosUI
import SwiftUI

/// Add (add.js): 1 Tag → 2 Basics → 3 Wardrobe → 4 Saved.
struct AddView: View {
    @Environment(AppModel.self) private var model
    @State private var step: Step = .tag
    @State private var uid = ""
    @State private var typedUID = ""
    @State private var name = ""
    @State private var owner: String?
    @State private var bin = ""
    @State private var dry = ""
    @State private var location = ""
    @State private var createdLocalID: String?
    @State private var uidError: String?
    /// "New garment from this": the purchase card to match when saved.
    @State private var fromCard: PurchaseCard?
    /// v0.2.8: a wardrobe-only garment (no NFC tag). Members always add these.
    @State private var noTag = false

    enum Step: Int { case tag = 1, basics, wardrobe, saved }

    var body: some View {
        if model.permissions.canUseAddFlow {
            flow.onAppear { if !model.permissions.isAdmin { noTag = true } }
        } else {
            MemberAddInfo()
        }
    }

    private var flow: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s4) {
                if let fromCard, step != .saved { FromCardBanner(card: fromCard) { self.fromCard = nil } }
                StepHeader(step: step.rawValue, total: model.store.wardrobeEnabled ? 4 : 3)
                switch step {
                case .tag: tagStep
                case .basics: basicsStep
                case .wardrobe: WardrobeStep(localID: createdLocalID ?? "") { step = .saved }
                case .saved: savedStep
                }
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Add garment")
        .onAppear(perform: consumePrefill)
        .onChange(of: model.router.addUID) { consumePrefill() }
        .onChange(of: model.router.addCard) { consumePrefill() }
    }

    private func consumePrefill() {
        if let card = model.router.addCard {
            model.router.addCard = nil
            fromCard = card
            // A garment from a purchase usually has no tag yet.
            noTag = model.permissions.hasUntagged
            if step != .tag { step = .tag }
        }
        guard let prefill = model.router.addUID else { return }
        model.router.addUID = nil
        choose(prefill)
    }

    private func choose(_ raw: String) {
        guard let normalized = TagUID.normalize(raw) else {
            uidError = "A tag ID is 8, 14 or 20 hex characters, like 04A1B2C3D4E5F6."
            return
        }
        if let existing = model.store.garment(uid: normalized) {
            uidError = "That tag already belongs to \(existing.name)."
            return
        }
        uidError = nil
        uid = normalized
        resetBasics()
        step = .basics
    }

    private func resetBasics() {
        name = fromCard?.name ?? ""
        owner = fromCard?.owner
        bin = model.store.washBins.first?.id ?? ""
        dry = model.store.dryTypes.first?.id ?? ""
        location = ""
    }

    // MARK: 1 Tag

    @ViewBuilder private var tagStep: some View {
        if model.permissions.hasUntagged, model.permissions.isAdmin {
            Picker("Tag", selection: $noTag) {
                Text("Tap a tag").tag(false)
                Text("No tag (wardrobe only)").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("add-tag-choice")
        }
        if noTag {
            noTagStep
        } else {
            tapTagStep
        }
    }

    @ViewBuilder private var noTagStep: some View {
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Wardrobe only", systemImage: "tag.slash").font(.headline)
                Text("No station will see it, so you set To laundry and Clean by hand. You can attach a tag later from the garment's page.")
                    .font(.subheadline).foregroundStyle(Hub.muted)
                Button {
                    uid = ""
                    resetBasics()
                    step = .basics
                } label: { Text("Next").frame(maxWidth: .infinity, minHeight: Hub.touch) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("no-tag-next")
            }
        }
    }

    @ViewBuilder private var tapTagStep: some View {
        let liveUnknown = model.store.liveTaps.filter(\.isUnknown)
        HubCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.title2).foregroundStyle(Hub.accent)
                        .symbolEffect(.variableColor.iterative, isActive: model.engine?.isListening == true)
                    VStack(alignment: .leading) {
                        Text("Tap the new tag on any station").font(.headline)
                        Text(model.engine?.isListening == true ? "Listening…" : "Waiting for Home Assistant…")
                            .font(.subheadline).foregroundStyle(Hub.muted)
                    }
                }
                if let tap = liveUnknown.first {
                    Button { choose(tap.uid) } label: {
                        Label("Use \(TagUID.display(tap.uid)) from \(Station.label(tap.station))", systemImage: "tag.fill")
                            .frame(maxWidth: .infinity, minHeight: Hub.touch)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if model.permissions.canPhoneTap {
                    // The Scan button at the bottom centre reads it with the iPhone.
                    Label("Or press Scan below and hold the tag near the top of your iPhone.", systemImage: "arrow.down.circle")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                        .accessibilityIdentifier("add-scan-hint")
                }
            }
        }

        let recent = model.store.unknownTags
        if !recent.isEmpty {
            SectionLabel("Recent unknown tags")
            ForEach(recent.prefix(8)) { tag in
                HStack {
                    Button { choose(tag.uid) } label: {
                        HStack {
                            Image(systemName: "tag").foregroundStyle(Hub.accent)
                            VStack(alignment: .leading) {
                                Text(TagUID.display(tag.uid)).font(.body.monospaced())
                                Text("\(Station.label(tag.station)) · \(Format.ago(tag.lastSeen))\(tag.count > 1 ? " · \(tag.count) taps" : "")")
                                    .font(.footnote).foregroundStyle(Hub.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Hub.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    if model.permissions.canDismissUnknownTags {
                        Button { model.perform(.dismissUnknown(tag.uid), label: "forgetting tag \(tag.uid)") } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .accessibilityLabel("Forget tag \(tag.uid)")
                        .frame(minWidth: Hub.touch, minHeight: Hub.touch)
                    }
                }
                .padding(12)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            }
        }

        SectionLabel("Enter tag ID")
        HStack {
            TextField("e.g. 04A1B2C3D4E5F6", text: $typedUID)
                .font(.body.monospaced())
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .onSubmit { choose(typedUID) }
                .accessibilityIdentifier("uid-field")
            Button("Next") { choose(typedUID) }.buttonStyle(.bordered).disabled(typedUID.isEmpty)
        }
        if let uidError { Text(uidError).font(.footnote).foregroundStyle(Hub.problem) }
    }

    // MARK: 2 Basics

    @ViewBuilder private var basicsStep: some View {
        HubCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tag").font(.caption).foregroundStyle(Hub.muted)
                if noTag { NoTagBadge() } else { Text(TagUID.display(uid)).font(.body.monospaced()) }
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Name")
            TextField("Navy cardigan", text: $name).textFieldStyle(.roundedBorder).accessibilityIdentifier("add-name")
        }
        if model.permissions.isAdmin {  // members add for themselves (the server forces it)
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Owner")
                Picker("Owner", selection: $owner) {
                    Text("No owner").tag(String?.none)
                    ForEach(model.store.meta.persons) { Text($0.name).tag(Optional($0.entityID)) }
                }
                .pickerStyle(.menu)
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Wash bin")
            ZonePicker(zones: model.store.washBins, selection: $bin)
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Dry type")
            ZonePicker(zones: model.store.dryTypes, selection: $dry)
        }
        if !noTag {  // an untagged garment has no location
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Where is it now?")
            Picker("Location", selection: $location) {
                Text("Not placed").tag("")
                Text("Closet 1").tag(Station.closet1)
                Text("Closet 2").tag(Station.closet2)
            }
            .pickerStyle(.segmented)
        }
        }
        HStack {
            Button("Back") { step = .tag }.buttonStyle(.bordered)
            Spacer()
            Button("Save") { create() }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || bin.isEmpty || dry.isEmpty)
                .accessibilityIdentifier("add-save")
        }
    }

    private func create() {
        let localID = "local-\(UUID().uuidString)"
        var command = LaundryCommand.createGarment(uid: noTag ? nil : uid, name: name.trimmingCharacters(in: .whitespaces), washBin: bin,
                                                   dryType: dry, owner: model.permissions.isAdmin ? owner : nil, notes: nil,
                                                   location: noTag || location.isEmpty ? nil : location)
        command.params["local_id"] = .string(localID)
        model.perform(command, label: "adding \(name)")
        if let card = fromCard {
            // Queued after the create; the outbox points it at the real id.
            let units = model.permissions.hasPurchaseGroups && card.unmatchedUnits > 1 ? 1 : nil
            model.perform(.matchPurchase(card: card.id, garment: localID, units: units), label: "matching \(card.name)")
            fromCard = nil
        }
        createdLocalID = localID
        step = model.store.wardrobeEnabled ? .wardrobe : .saved
    }

    // MARK: 4 Saved

    @ViewBuilder private var savedStep: some View {
        HubCard(padding: Hub.Space.s5) {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Hub.ok)
                Text("Saved \(name)").font(.title3.bold())
                if model.engine?.isConnected == false {
                    Text("It'll reach Home Assistant when you're back online.").font(.subheadline).foregroundStyle(Hub.muted)
                }
            }
            .frame(maxWidth: .infinity)
        }
        Button {
            uid = ""
            typedUID = ""
            createdLocalID = nil
            noTag = !model.permissions.isAdmin
            step = .tag
        } label: { Text("Add another").frame(maxWidth: .infinity, minHeight: Hub.touch) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("add-another")
        if let localID = createdLocalID, let garment = model.store.garment(resolving: localID) {
            Button { model.router.openGarment(garment.id) } label: {
                Text("View \(garment.name)").frame(maxWidth: .infinity, minHeight: Hub.touch)
            }
            .buttonStyle(.bordered)
        }
    }
}

struct StepHeader: View {
    let step: Int
    let total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...total, id: \.self) { index in
                Capsule().fill(index <= step ? Hub.accent : Hub.border).frame(height: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(min(step, total)) of \(total)")
    }
}

/// 3 Wardrobe: photos, import from a link, purchase details, recent orders.
struct WardrobeStep: View {
    @Environment(AppModel.self) private var model
    let localID: String
    var done: () -> Void
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var link = ""
    @State private var preview: ImportPreview?
    @State private var importing = false
    @State private var suggestions: [PurchaseCard] = []
    @State private var store = ""
    @State private var price = ""

    /// By id (local, then the server's), never by tag: untagged garments have none.
    var garment: Garment? { model.store.garment(resolving: localID) }
    /// Server id (import/apply and purchase matching need it).
    var serverID: String? { garment.flatMap { $0.id.hasPrefix("local-") ? nil : $0.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: Hub.Space.s4) {
            if let garment {
                HubCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel("Photos")
                        if !(garment.photoURLs ?? []).isEmpty {
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(garment.photoURLs ?? [], id: \.name) { photo in
                                        GarmentPhoto(garment: garment, photo: photo).frame(width: 84, height: 84)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                }
                            }
                        }
                        HStack {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }.buttonStyle(.bordered)
                            }
                            PhotosPicker(selection: $photoItem, matching: .images) { Label("Library", systemImage: "photo") }
                                .buttonStyle(.bordered)
                        }
                        Text("iPhone photos (HEIC) are converted to JPEG on the phone.").font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                if model.permissions.canImportURL { importCard }
                purchaseCard(garment)
                if !suggestions.isEmpty { suggestionsCard }
            }
            Button { done() } label: { Text("Done").frame(maxWidth: .infinity, minHeight: Hub.touch) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("wardrobe-done")
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in if let garment { _ = model.addPhoto(data, to: garment) } }.ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item, let garment else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { _ = model.addPhoto(data, to: garment) }
                photoItem = nil
            }
        }
        .task(id: serverID) { await loadSuggestions() }
    }

    private var importCard: some View {
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Import from link")
                HStack {
                    TextField("Product page URL", text: $link).keyboardType(.URL).textInputAutocapitalization(.never)
                        .textFieldStyle(.roundedBorder)
                    Button(importing ? "…" : "Preview") { Task { await runImport() } }
                        .buttonStyle(.bordered).disabled(link.isEmpty || importing)
                }
                if let preview {
                    VStack(alignment: .leading, spacing: 4) {
                        if let title = preview.productTitle ?? preview.name { Text(title).font(.headline) }
                        Text([preview.brand, preview.size?.label, Format.money(preview.purchase?.price, preview.purchase?.currency),
                              preview.colors?.map(\.name).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Hub.muted)
                        Button("Save to garment") { Task { await applyImport(preview) } }
                            .buttonStyle(.borderedProminent)
                            .disabled(serverID == nil)
                        if serverID == nil { Text("Waiting for Home Assistant to save the garment…").font(.footnote).foregroundStyle(Hub.muted) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func purchaseCard(_ garment: Garment) -> some View {
        if model.permissions.canEditField("purchase", of: garment) {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Purchase details")
                    TextField("Store", text: $store).textFieldStyle(.roundedBorder)
                    TextField("Price", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                    Button("Save details") {
                        let purchase = PurchaseInfo(store: store.isEmpty ? nil : store, price: Double(price),
                                                    currency: model.store.meta.wardrobe.currency, source: "manual")
                        model.perform(.wardrobe(garment.id, ["purchase": (try? JSONValue.from(purchase)) ?? .null]),
                                      label: "your edit to \(garment.name)")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isEmpty && price.isEmpty)
                }
            }
        }
    }

    private var suggestionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("From a recent order?")
            ForEach(suggestions) { card in
                HStack(spacing: 12) {
                    CardPhoto(card: card).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading) {
                        Text(card.name).font(.subheadline.weight(.semibold))
                        Text([card.store, card.size, card.color].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                    Spacer()
                    Button("Match") {
                        guard let serverID else { return }
                        model.perform(.matchPurchase(card: card.id, garment: serverID), label: "matching \(card.name)")
                        suggestions.removeAll { $0.id == card.id }
                    }
                    .buttonStyle(.bordered)
                    .disabled(serverID == nil)
                }
                .padding(10)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            }
        }
    }

    private func loadSuggestions() async {
        guard model.permissions.canUsePurchases, let garment else { return }
        guard let result = await model.call(.suggestPurchases(owner: garment.owner, washBin: garment.washBin)),
              let cards = try? result["cards"]?.decode([PurchaseCard].self) else { return }
        suggestions = Array(cards.prefix(4))
    }

    private func runImport() async {
        importing = true
        defer { importing = false }
        guard let result = await model.call(.importURL(link), timeout: .seconds(45)) else { return }
        preview = try? result.decode(ImportPreview.self)
    }

    private func applyImport(_ preview: ImportPreview) async {
        guard let serverID else { return }
        _ = await model.call(.applyImport(serverID, token: preview.token, fields: preview.availableFields,
                                          images: Array(preview.images.indices)))
        self.preview = nil
        link = ""
    }
}

/// "From purchase: Oxford shirt · Uniqlo" at the top of Add.
private struct FromCardBanner: View {
    let card: PurchaseCard
    var clear: () -> Void

    var body: some View {
        HubCard {
            HStack(spacing: 12) {
                CardPhoto(card: card).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text("New garment from a purchase").font(.caption).foregroundStyle(Hub.muted)
                    Text(card.name).font(.headline).lineLimit(2)
                    if let store = card.store { Text(store).font(.footnote).foregroundStyle(Hub.muted) }
                }
                Spacer(minLength: 0)
                Button(action: clear) { Image(systemName: "xmark.circle.fill").foregroundStyle(Hub.muted) }
                    .accessibilityLabel("Don't link the purchase")
                    .frame(minWidth: Hub.touch, minHeight: Hub.touch)
            }
        }
        .accessibilityIdentifier("add-from-card")
    }
}

/// Members can't create garments (admin-only, or the server's member enrolment).
private struct MemberAddInfo: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            HubCard(padding: Hub.Space.s5) {
                VStack(spacing: 12) {
                    Image(systemName: "tag").font(.largeTitle).foregroundStyle(Hub.accent)
                    Text("Adding garments").font(.title3.bold())
                    Text("An admin adds new garments in Laundry Hub. Press Scan to look up a garment that's already yours.")
                        .multilineTextAlignment(.center).foregroundStyle(Hub.muted)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Add garment")
        .accessibilityIdentifier("member-add-info")
    }
}
