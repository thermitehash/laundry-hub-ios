import PhotosUI
import SwiftUI

/// Tried & returned (closet.js `tryonsView`): totals, the 14-day reminder, one
/// card per item with its outcome and reason chips (Sent back / Refunded / Kept it
/// after all / Remove), size notes per brand, and "Tried on in store".
struct TryonsView: View {
    @Environment(AppModel.self) private var model
    @State private var chosenOwner: String?
    @State private var filter = "all"
    @State private var confirmRemove: TryOn?

    static let filters: [(id: String, label: String)] = [
        ("all", "All"), ("returning", "Returning"), ("returned", "Returned"), ("refunded", "Refunded"), ("overdue", "Overdue"),
    ]

    var owners: [String] { model.store.feedOwners }
    var owner: String? { chosenOwner.flatMap { owners.contains($0) ? $0 : nil } ?? owners.first }

    var body: some View {
        let summary = owner.flatMap { model.store.meta.tryons[$0] } ?? TryonSummary()
        let currency = model.store.meta.wardrobe.currency
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s4) {
                if owners.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(owners, id: \.self) { o in
                            Chip(label: model.store.personName(o), isOn: o == owner, clears: false) { chosenOwner = o }
                        } }
                    }
                }
                totals(summary, currency: currency)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Self.filters, id: \.id) { f in
                        Chip(label: f.label, count: count(summary, f.id), isOn: filter == f.id, clears: false) { filter = f.id }
                            .accessibilityIdentifier("tryon-filter-\(f.id)")
                    } }
                }
                let items = filtered(summary)
                if items.isEmpty {
                    HubCard {
                        VStack(spacing: 6) {
                            Text("Nothing tried and returned").font(.headline)
                            Text("Use “Tried — returning” on a purchase, or “Returned it” on a garment.")
                                .font(.subheadline).foregroundStyle(Hub.muted).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                ForEach(items) { item in TryonCard(item: item, confirmRemove: $confirmRemove) }
                if !summary.sizeNotes.isEmpty {
                    SectionLabel("Size notes")
                    HubCard {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(summary.sizeNotes.keys.sorted(), id: \.self) { brand in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(brand).foregroundStyle(Hub.muted)
                                    Spacer()
                                    Text(summary.sizeNotes[brand, default: []].prefix(4).map(\.text).joined(separator: " · "))
                                        .multilineTextAlignment(.trailing)
                                }
                                .font(.subheadline)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .accessibilityIdentifier("size-notes-section")
                }
                if !summary.triedInStore.isEmpty {
                    SectionLabel("Left in store")
                    HubCard {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(summary.triedInStore.prefix(10)) { item in
                                Text([item.name ?? item.brand ?? "Item", item.store, item.size.map { "size \($0)" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline)
                            }
                        }
                    }
                }
                SectionLabel("Tried on in store")
                InStoreAddForm(owner: owner)
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Tried & returned")
        .refreshable { await model.refreshTryons() }
        .task { await model.refreshTryons() }
        .alert("Remove this from Tried & returned?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Remove", role: .destructive) { if let item = confirmRemove { model.deleteTryon(item) } }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tryons-view")
    }

    private func totals(_ summary: TryonSummary, currency: String?) -> some View {
        HubCard {
            VStack(alignment: .leading, spacing: 6) {
                (Text("\(summary.count)").bold() + Text(" returned or returning"))
                HStack {
                    Text("Waiting for refunds: ") + Text(Format.money(summary.waitingRefund, currency) ?? "—").bold()
                    Spacer()
                }
                Text("Refunded: ") + Text(Format.money(summary.refunded, currency) ?? "—").bold()
                let overdue = max(summary.overdue, summary.items.filter { $0.isOverdue() }.count)
                if overdue > 0 {
                    Label("\(overdue) still returning after 14 days", systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Hub.problem)
                        .accessibilityIdentifier("tryon-overdue")
                }
            }
            .font(.subheadline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tryon-totals")
    }

    private func filtered(_ summary: TryonSummary) -> [TryOn] {
        switch filter {
        case "all": summary.items
        case "overdue": summary.items.filter { $0.isOverdue() }
        default: summary.items.filter { $0.outcome == filter }
        }
    }

    private func count(_ summary: TryonSummary, _ id: String) -> Int? {
        id == "all" ? nil : id == "overdue" ? summary.items.filter { $0.isOverdue() }.count : summary.items.filter { $0.outcome == id }.count
    }
}

struct TryonCard: View {
    @Environment(AppModel.self) private var model
    let item: TryOn
    @Binding var confirmRemove: TryOn?
    @State private var reasons: [String] = []

    var body: some View {
        HubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(item.name ?? "Item").font(.headline)
                    Spacer()
                    TagPill(text: TryOn.outcomeLabel(item.outcome), tint: item.outcome == "refunded" ? Hub.ok : Hub.accent)
                }
                Text(meta).font(.subheadline).foregroundStyle(Hub.muted)
                if item.isOverdue() {
                    Text("Still returning after 14 days").font(.footnote.weight(.semibold)).foregroundStyle(Hub.problem)
                }
                ReasonChips(reasons: TryOn.reasons, selected: $reasons) { model.updateTryon(item, reasons: $0) }
                FlowLayout {
                    if item.outcome == "returning" {
                        Button("Sent back") { model.updateTryon(item, outcome: "returned") }.buttonStyle(.small)
                            .accessibilityIdentifier("tryon-sent-back")
                    }
                    if item.outcome != "refunded" {
                        Button("Refunded") { model.updateTryon(item, outcome: "refunded") }.buttonStyle(.small)
                            .accessibilityIdentifier("tryon-refunded")
                    }
                    Button("Kept it after all") { model.updateTryon(item, outcome: "kept") }.buttonStyle(.small)
                    Button("Remove") { confirmRemove = item }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: Hub.touch)
                }
            }
        }
        .onAppear { reasons = item.reasons }
        .onChange(of: item.reasons) { _, new in reasons = new }
        .accessibilityIdentifier("tryon-\(item.id)")
    }

    private var meta: String {
        var parts = [item.store, item.brand != item.store ? item.brand : nil, item.size.map { "size \($0)" },
                     Format.money(item.price, item.currency ?? model.store.meta.wardrobe.currency),
                     item.at.map { Format.day($0) }].compactMap { $0 }
        if let refund = item.refund, let amount = Format.money(refund.amount, refund.currency ?? item.currency) {
            parts.append("refunded \(amount)")
        }
        return parts.joined(separator: " · ")
    }
}

/// "Tried on in store": photos of the item and its label (the server's AI reads
/// the label, then deletes it), a store picker, what it was, reasons and fit,
/// then Left it there / Bought it. Bought it also adds an untagged garment.
struct InStoreAddForm: View {
    @Environment(AppModel.self) private var model
    let owner: String?
    @State private var store = ""
    @State private var name = ""
    @State private var brand = ""
    @State private var size = ""
    @State private var price = ""
    @State private var reasons: [String] = []
    @State private var itemPhoto: Data?
    @State private var reading = false
    @State private var tried: TriedBefore?
    @State private var notes: [SizeNote] = []
    @State private var message: String?
    @State private var camera: CameraTarget?
    @State private var labelPick: PhotosPickerItem?
    @State private var saving = false

    enum CameraTarget: String, Identifiable { case item, label; var id: String { rawValue } }

    var knownStores: [String] {
        var names = Set<String>()
        for card in model.store.waitingCards + model.store.archivedCards { if let s = card.store { names.insert(s) } }
        for g in model.store.garments { if let s = g.purchase?.store { names.insert(s) } }
        for summary in model.store.meta.tryons.values { for t in summary.items + summary.triedInStore { if let s = t.store { names.insert(s) } } }
        return names.sorted()
    }

    var body: some View {
        HubCard {
            VStack(alignment: .leading, spacing: 12) {
                if model.store.meta.wardrobe.aiEntity != nil {
                    HStack {
                        Button { camera = .item } label: {
                            Label(itemPhoto == nil ? "Photo of it" : "Photo added", systemImage: Hub.Icon.camera)
                        }
                        .buttonStyle(.small)
                        .accessibilityIdentifier("instore-item-photo")
                        Button { camera = .label } label: {
                            Label(reading ? "Reading…" : "Read a label or price tag", systemImage: Hub.Icon.camera)
                        }
                        .buttonStyle(.smallProminent)
                        .disabled(reading)
                        .accessibilityIdentifier("instore-read-label")
                    }
                    PhotosPicker(selection: $labelPick, matching: .images) {
                        Text("Or choose a label photo").font(.footnote)
                    }
                    Text("The label photo is only read, then deleted.").font(.footnote).foregroundStyle(Hub.muted)
                }
                if let tried { TriedBeforeBadge(tried: tried) }
                if !notes.isEmpty, !brand.isEmpty { SizeNotesBadge(brand: brand, notes: notes) }
                HStack {
                    TextField("Store", text: $store).textFieldStyle(.roundedBorder).accessibilityIdentifier("instore-store")
                    if !knownStores.isEmpty {
                        Menu {
                            ForEach(knownStores, id: \.self) { s in Button(s) { store = s } }
                        } label: { Image(systemName: "chevron.down.circle").font(.title3) }
                        .accessibilityLabel("Choose a store")
                    }
                }
                TextField("Brand", text: $brand).textFieldStyle(.roundedBorder)
                TextField("What", text: $name).textFieldStyle(.roundedBorder).accessibilityIdentifier("instore-name")
                HStack {
                    TextField("Size", text: $size).textFieldStyle(.roundedBorder)
                    TextField("Price", text: $price).textFieldStyle(.roundedBorder).keyboardType(.decimalPad)
                }
                Text("Fit").font(.subheadline).foregroundStyle(Hub.muted)
                ReasonChips(reasons: TryOn.fitReasons, selected: $reasons)
                Text("Other reasons").font(.subheadline).foregroundStyle(Hub.muted)
                ReasonChips(reasons: TryOn.reasons.filter { !TryOn.fitReasons.contains($0) }, selected: $reasons)
                if let message { Text(message).font(.footnote).foregroundStyle(Hub.problem) }
                HStack {
                    Button("Left it there") { save("not_bought") }.buttonStyle(.small).disabled(saving)
                        .accessibilityIdentifier("instore-left")
                    Button("Bought it") { save("kept") }.buttonStyle(.smallProminent).disabled(saving)
                        .accessibilityIdentifier("instore-bought")
                }
            }
        }
        .fullScreenCover(item: $camera) { target in
            CameraPicker { data in
                if target == .item { itemPhoto = PhotoProcessor.jpeg(from: data) } else { readLabel(data) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: labelPick) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { readLabel(data) }
                labelPick = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("instore-form")
    }

    private func readLabel(_ data: Data) {
        guard let jpeg = PhotoProcessor.jpeg(from: data) else { message = "That photo couldn't be read."; return }
        reading = true
        message = nil
        Task {
            defer { reading = false }
            guard let result = await model.call(.tryonReadLabel(owner: owner, jpeg: jpeg), timeout: .seconds(90)),
                  let label = try? result.decode(LabelRead.self) else { return }
            if let v = label.brand, !v.isEmpty { brand = v; if store.isEmpty { store = v } }
            if let v = label.name, !v.isEmpty { name = v }
            if let v = label.size, !v.isEmpty { size = v }
            if let v = label.price, v > 0 { price = String(format: "%.2f", v) }
            tried = label.triedBefore
            notes = label.sizeNotes
        }
    }

    private func save(_ outcome: String) {
        guard !name.isEmpty || !brand.isEmpty else { message = "Add what it was, or the brand"; return }
        saving = true
        message = nil
        Task {
            defer { saving = false }
            let amount = Double(price.replacingOccurrences(of: ",", with: "."))
            guard let result = await model.call(.tryonAdd(owner: owner, store: store, name: name, brand: brand, size: size,
                                                          price: amount, currency: model.store.meta.wardrobe.currency,
                                                          outcome: outcome, reasons: reasons)) else { return }
            // Bought it: the item photo goes onto the new (untagged) garment.
            if outcome == "kept", let photo = itemPhoto, let garment = try? result["garment"]?.decode(Garment.self) {
                _ = model.addPhoto(photo, garmentID: garment.id, name: garment.name)
            }
            model.showToast(outcome == "kept" ? "Added to your closet (no tag yet)" : "Saved")
            store = ""; name = ""; brand = ""; size = ""; price = ""; reasons = []; itemPhoto = nil; tried = nil; notes = []
            await model.refreshTryons()
        }
    }
}
