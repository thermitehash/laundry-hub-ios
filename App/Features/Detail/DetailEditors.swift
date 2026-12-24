import PhotosUI
import SwiftUI

enum DetailEditor: Identifiable, Hashable {
    case basics, field(String), size, wearFor, purchase
    /// 1.18: the review's pickers (Laundry Hub 0.3.29 `garment_structured`).
    case structured
    var id: String {
        switch self {
        case .structured: "structured"
        case .basics: "basics"
        case .field(let f): "field-\(f)"
        case .size: "size"
        case .wearFor: "wearFor"
        case .purchase: "purchase"
        }
    }
}

struct DetailEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    let editor: DetailEditor

    var body: some View {
        Group {
            switch editor {
            case .basics: BasicsEditor(garment: garment)
            case .field(let field): FieldEditor(garment: garment, field: field)
            case .size: SizeEditor(garment: garment)
            case .wearFor: WearForEditor(garment: garment)
            case .purchase: PurchaseEditor(garment: garment)
            case .structured: StructuredGarmentEditor(garment: garment)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

/// Name, notes; admins also owner, wash bin, dry type.
struct BasicsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    @State private var name = ""
    @State private var notes = ""
    @State private var owner: String?
    @State private var bin = ""
    @State private var dry = ""

    var body: some View {
        let p = model.permissions
        Form {
            Section("Name") { TextField("Name", text: $name).accessibilityIdentifier("edit-name") }
            Section("Notes") { TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8) }
            if p.canEditField("owner", of: garment) {
                Section("Owner") {
                    Picker("Owner", selection: $owner) {
                        Text("No owner").tag(String?.none)
                        ForEach(model.store.meta.persons) { Text($0.name).tag(Optional($0.entityID)) }
                    }
                    .accessibilityIdentifier("edit-owner")
                }
                Section("Wash bin") { ZonePicker(zones: model.store.washBins, selection: $bin) }
                Section("Dry type") { ZonePicker(zones: model.store.dryTypes, selection: $dry) }
            }
        }
        .navigationTitle("Edit")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear {
            name = garment.name
            notes = garment.notes
            owner = garment.owner
            bin = garment.washBin
            dry = garment.dryType
        }
    }

    private func save() {
        var changes: [String: JSONValue] = [:]
        if name != garment.name { changes["name"] = .string(name) }
        if notes != garment.notes { changes["notes"] = .string(notes) }
        if model.permissions.canEditField("owner", of: garment) {
            if owner != garment.owner { changes["owner"] = JSONValue(owner) }
            if bin != garment.washBin { changes["wash_bin"] = .string(bin) }
            if dry != garment.dryType { changes["dry_type"] = .string(dry) }
        }
        if !changes.isEmpty { model.perform(.updateGarment(garment.id, changes), label: "your edit to \(garment.name)") }
        dismiss()
    }
}

struct ZonePicker: View {
    let zones: [Zone]
    @Binding var selection: String

    var body: some View {
        FlowLayout {
            ForEach(zones) { zone in
                Button { selection = zone.id } label: {
                    HStack(spacing: 8) {
                        ZoneDot(zone.color, size: 20)
                        Text(zone.name)
                        if selection == zone.id { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                    }
                    .padding(.horizontal, 12).frame(minHeight: Hub.touch)
                    .background(selection == zone.id ? Hub.accentTint : Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                    .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(selection == zone.id ? Hub.accent : Hub.border))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == zone.id ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// One description field. Saving locks it; "Reset to AI" unlocks.
struct FieldEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    let field: String
    @State private var picked: [String] = []
    @State private var text = ""
    /// 1.12: Color can be matched with the camera or a photo (Laundry Hub 0.3.18's color vocabulary).
    @State private var camera = false
    @State private var photo: PhotosPickerItem?
    @State private var matchNote: String?

    var isList: Bool { Taxonomy.listFields.contains(field) || field == "style_tags" }

    var body: some View {
        let taxonomy = model.store.taxonomy
        Form {
            if field == "summary" {
                TextField("Summary", text: $text, axis: .vertical).lineLimit(2...5)
            } else if field == "style_tags" {
                TextField("Comma-separated tags", text: $text)
            } else {
                Section {
                    FlowLayout {
                        let options = taxonomy.options(field, types: field == "subtype" ? [garment.description?.type].compactMap { $0 } : [])
                        ForEach(options, id: \.self) { value in
                            Chip(label: Taxonomy.valueLabel(field, value), hex: field == "colors" ? taxonomy.hex(value) : nil,
                                 isOn: picked.contains(value)) { toggle(value) }
                        }
                    }
                } footer: {
                    if let max = Taxonomy.maxItems[field] { Text("Up to \(max).") }
                }
                if field == "colors", colorVocabulary != nil {
                    Section {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { camera = true } label: { Label("Match with camera", systemImage: "camera.viewfinder") }
                                .accessibilityIdentifier("field-color-camera")
                        }
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("From a photo", systemImage: "photo")
                        }
                        .accessibilityIdentifier("field-color-photo")
                        if let matchNote {
                            Text(matchNote).font(.footnote).foregroundStyle(Hub.muted)
                                .accessibilityIdentifier("field-color-match")
                        }
                    } footer: {
                        Text("Names the garment's color for you. Nothing is recorded or sent.")
                    }
                }
            }
            if garment.isLocked(field), garment.descriptionAI[field] != nil {
                Button("Reset to AI") {
                    model.perform(.resetField(garment.id, field), label: "your edit to \(garment.name)")
                    dismiss()
                }
            }
        }
        .navigationTitle(Taxonomy.fieldLabel(field))
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } } }
        // On the Form, not a Section: a Section's modifiers apply to each of its rows (DECISIONS #214).
        .sheet(isPresented: $camera) {
            if let vocab = colorVocabulary { ColorCameraSheet(vocab: vocab) { match in use(match) } }
        }
        .onChange(of: photo) { _, item in
            guard let item, let vocab = colorVocabulary else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let rgb = ColorSampler.average(data),
                      let match = vocab.nearestColor(red: rgb.red, green: rgb.green, blue: rgb.blue) else {
                    matchNote = "Couldn't read a color from that photo."
                    return
                }
                use(match)
            }
        }
        .onAppear {
            let values = garment.description?.values(field) ?? []
            picked = values
            text = field == "style_tags" ? values.joined(separator: ", ") : values.first ?? ""
        }
    }

    /// The review's color names and shades, when this Home Assistant sends them.
    private var colorVocabulary: ReviewVocabulary? {
        model.permissions.hasStructuredReview ? model.store.meta.reviewVocabulary : nil
    }

    /// A camera or photo match becomes this garment's color value: the shade when the closet
    /// has it as a color ("navy"), otherwise its family ("blue"), as Laundry Hub saves review picks.
    private func use(_ match: ColorMatch) {
        let options = Set(model.store.taxonomy.options("colors"))
        guard let value = [match.shade, match.family].compactMap({ $0 }).first(where: options.contains) else {
            matchNote = "Looks like \(match.label), which isn't one of the closet's colors."
            return
        }
        let label = Taxonomy.valueLabel(field, value)
        if picked.contains(value) {
            matchNote = "Looks like \(match.label): \(label) is already picked."
        } else if picked.count >= (Taxonomy.maxItems[field] ?? 9) {
            matchNote = "Looks like \(match.label). Remove a color to add \(label)."
        } else {
            picked.append(value)
            matchNote = "Looks like \(match.label): added \(label)."
        }
        AccessibilityNotification.Announcement("Looks like \(match.label)").post()
    }

    private func toggle(_ value: String) {
        if isList {
            if let i = picked.firstIndex(of: value) { picked.remove(at: i) } else if picked.count < (Taxonomy.maxItems[field] ?? 9) { picked.append(value) }
        } else {
            picked = picked == [value] ? [] : [value]
        }
    }

    private func save() {
        let value: JSONValue
        switch field {
        case "summary": value = text.isEmpty ? .null : .string(text)
        case "style_tags":
            let tags = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            value = tags.isEmpty ? .null : JSONValue(tags)
        case "formality", "warmth": value = JSONValue(picked.first.flatMap(Int.init))
        default: value = isList ? (picked.isEmpty ? .null : JSONValue(picked)) : JSONValue(picked.first)
        }
        model.perform(.describeFields(garment.id, [field: value]), label: "your edit to \(garment.name)")
        dismiss()
    }
}

struct SizeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    @State private var size = GarmentSize()

    var body: some View {
        let taxonomy = model.store.taxonomy
        Form {
            TextField("Size label, e.g. M or 32x30", text: Binding($size.label, default: ""))
            Picker("System", selection: Binding($size.system, default: "letter")) {
                ForEach(taxonomy.sizeSystems, id: \.self) { Text($0.capitalized).tag($0) }
            }
            Picker("Cut", selection: Binding($size.cut, default: "regular")) {
                ForEach(taxonomy.sizeCuts, id: \.self) { Text($0.capitalized).tag($0) }
            }
            TextField("Note (runs small…)", text: Binding($size.brandSizeNote, default: ""))
        }
        .navigationTitle("Size")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let json = (try? JSONValue.from(size)) ?? .null
                    model.perform(.wardrobe(garment.id, ["size": json]), label: "your edit to \(garment.name)")
                    dismiss()
                }
            }
        }
        .onAppear { size = garment.size ?? GarmentSize(system: "letter", cut: "regular") }
    }
}

struct WearForEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment

    var body: some View {
        let workLabel = model.store.workLabel(for: garment.owner)
        List(model.store.taxonomy.wearFor, id: \.self) { value in
            Button {
                model.perform(.wardrobe(garment.id, ["wear_for": .string(value)]), label: "your edit to \(garment.name)")
                dismiss()
            } label: {
                HStack {
                    Text(Taxonomy.wearForLabel(value, workLabel: workLabel))
                    Spacer()
                    if garment.wearFor == value { Image(systemName: "checkmark").foregroundStyle(Hub.accent) }
                }
            }
            .tint(Hub.ink)
        }
        .navigationTitle("Wear for")
    }
}

struct PurchaseEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    @State private var brand = ""
    @State private var purchase = PurchaseInfo()
    @State private var price = ""

    var body: some View {
        Form {
            TextField("Brand", text: $brand)
            TextField("Store", text: Binding($purchase.store, default: ""))
            TextField("Bought on (YYYY-MM-DD)", text: Binding($purchase.purchasedOn, default: ""))
            TextField("Price", text: $price).keyboardType(.decimalPad)
            TextField("Order number", text: Binding($purchase.orderRef, default: ""))
            TextField("Product link", text: Binding($purchase.productURL, default: "")).keyboardType(.URL).textInputAutocapitalization(.never)
        }
        .navigationTitle("Purchase")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    purchase.price = Double(price.replacingOccurrences(of: ",", with: "."))
                    purchase.currency = purchase.currency ?? model.store.meta.wardrobe.currency
                    purchase.source = purchase.source ?? "manual"
                    model.perform(.wardrobe(garment.id, ["brand": brand.isEmpty ? .null : .string(brand),
                                                         "purchase": (try? JSONValue.from(purchase)) ?? .null]),
                                  label: "your edit to \(garment.name)")
                    dismiss()
                }
            }
        }
        .onAppear {
            brand = garment.brand ?? ""
            purchase = garment.purchase ?? PurchaseInfo()
            price = purchase.price.map { String($0) } ?? ""
        }
    }
}

extension Binding {
    /// Edit an optional string with a text field ("" ↔ nil).
    init(_ source: Binding<String?>, default value: String) where Value == String {
        self.init(get: { source.wrappedValue ?? value }, set: { source.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}
