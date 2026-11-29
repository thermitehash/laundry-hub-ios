#if os(iOS)
import LaundryAPI
import SwiftUI

/// The editable import preview (add.js `smartPreview`), shared by the app and
/// the "Add to Laundry Hub" Share extension. It shows how the server read the
/// item (`method_label`), duplicate and "Tried before" warnings, the photos to
/// keep, every field, the store's styling and related products. Nothing is saved
/// until "Add garment".
public struct SmartPreviewForm: View {
    public struct Result: Sendable {
        public var edits: [String: JSONValue]
        public var images: [Int]?
        public var owner: String?
    }

    let preview: SmartPreview
    let persons: [Person]
    let canChooseOwner: Bool
    let sizeNotes: [SizeNote]
    let currency: String?
    let resolveImage: (String) -> URL?
    let save: (Result) async -> String?
    let cancel: () -> Void

    @State private var edits: SmartEdits
    @State private var keep: Set<Int>
    @State private var owner: String?
    @State private var saving = false
    @State private var error: String?

    public init(preview: SmartPreview, persons: [Person], canChooseOwner: Bool, sizeNotes: [SizeNote] = [],
                currency: String?, resolveImage: @escaping (String) -> URL?,
                save: @escaping (Result) async -> String?, cancel: @escaping () -> Void) {
        self.preview = preview
        self.persons = persons
        self.canChooseOwner = canChooseOwner
        self.sizeNotes = sizeNotes
        self.currency = currency
        self.resolveImage = resolveImage
        self.save = save
        self.cancel = cancel
        _edits = State(initialValue: SmartEdits(preview))
        _keep = State(initialValue: Set(preview.images.indices))
        _owner = State(initialValue: preview.owner)
    }

    public var body: some View {
        Form {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text(preview.purchase?.store ?? "New garment").font(.headline)
                    Spacer()
                    Text(preview.methodText)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Hub.accentTint, in: Capsule())
                        .foregroundStyle(Hub.accent)
                        .accessibilityIdentifier("smart-method")
                }
                if let duplicates = preview.duplicates, duplicates.count > 0 {
                    Label(duplicates.text, systemImage: "square.on.square")
                        .font(.subheadline).foregroundStyle(Hub.warn)
                        .accessibilityIdentifier("smart-duplicates")
                }
                if let tried = preview.triedBefore {
                    Label(tried.text, systemImage: Hub.Icon.return)
                        .font(.subheadline).foregroundStyle(Hub.warn)
                        .accessibilityIdentifier("smart-tried-before")
                }
                if !sizeNotes.isEmpty, !edits.brand.isEmpty {
                    Label("Size notes · \(edits.brand): " + sizeNotes.prefix(3).map(\.text).joined(separator: " · "),
                          systemImage: Hub.Icon.fit)
                        .font(.subheadline)
                        .accessibilityIdentifier("smart-size-notes")
                }
            }
            if !preview.images.isEmpty {
                Section("Photos") {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(preview.images.indices, id: \.self) { index in
                                Button {
                                    if keep.contains(index) { keep.remove(index) } else { keep.insert(index) }
                                } label: {
                                    AsyncImage(url: resolveImage(preview.images[index])) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: { Hub.accentTint }
                                    .frame(width: 88, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: keep.contains(index) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(keep.contains(index) ? Hub.accent : .white)
                                            .padding(4)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Use photo \(index + 1)")
                                .accessibilityAddTraits(keep.contains(index) ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            Section {
                field("Name", $edits.name, id: "smart-name")
                field("Brand", $edits.brand, id: "smart-brand")
                if !preview.sizes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(preview.sizes, id: \.self) { size in
                                let on = edits.size == size
                                Button(size) { edits.size = size }
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 12).frame(minHeight: 34)
                                    .foregroundStyle(on ? Hub.onAccent : Hub.ink)
                                    .background(on ? Hub.accent : Hub.card, in: Capsule())
                                    .overlay(Capsule().strokeBorder(on ? .clear : Hub.borderStrong))
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
                field("Size", $edits.size, prompt: preview.sizeNeeded ? "Pick a size" : nil, id: "smart-size")
                field("Colour", $edits.color, id: "smart-color")
                field("Material", $edits.material, id: "smart-material")
                field("Care", $edits.care, id: "smart-care")
                field("Store", $edits.store, id: "smart-store")
                field("Price\(currency.map { " (\($0))" } ?? "")", $edits.price, keyboard: .decimalPad, id: "smart-price")
                if canChooseOwner, persons.count > 1 {
                    Picker("For", selection: $owner) {
                        ForEach(persons) { Text($0.name).tag(Optional($0.entityID)) }
                    }
                }
            }
            if preview.stylingNotes != nil || !preview.relatedItems.isEmpty {
                Section("From the store page") {
                    if let notes = preview.stylingNotes {
                        Text("Styled like the store photos: \(notes)").font(.subheadline)
                    }
                    ForEach(preview.relatedItems) { item in
                        HStack {
                            Text(item.kindLabel).font(.caption.weight(.semibold)).foregroundStyle(Hub.accent)
                            Text(item.name)
                            Spacer()
                            if let owned = item.ownedLike { Text("You have: \(owned.name)").font(.footnote).foregroundStyle(Hub.muted) }
                        }
                        .font(.subheadline)
                    }
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(Hub.problem).font(.subheadline) }
            }
        }
        .navigationTitle("Check the details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel).accessibilityIdentifier("smart-cancel") }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Adding…" : "Add garment") { submit() }
                    .disabled(saving || edits.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("smart-save")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smart-preview")
    }

    private func field(_ label: String, _ text: Binding<String>, prompt: String? = nil, keyboard: UIKeyboardType = .default,
                       id: String) -> some View {
        LabeledContent(label) {
            TextField(prompt ?? label, text: text)
                .multilineTextAlignment(.trailing)
                .keyboardType(keyboard)
                .accessibilityIdentifier(id)
        }
    }

    private func submit() {
        saving = true
        error = nil
        let images = preview.images.isEmpty ? nil : keep.sorted()
        let result = Result(edits: edits.changes(from: preview), images: images,
                            owner: canChooseOwner && owner != preview.owner ? owner : nil)
        Task {
            error = await save(result)
            saving = false
        }
    }
}
#endif
