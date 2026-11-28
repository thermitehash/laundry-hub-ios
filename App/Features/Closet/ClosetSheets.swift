import SwiftUI

/// Every taxonomy facet with counts, plus formality/warmth ranges (filtersSheet).
struct FilterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let query = model.store.query
        let filters = model.router.closetFilters
        let taxonomy = model.store.taxonomy
        Form {
            ForEach(Taxonomy.facets, id: \.self) { field in
                if field != "subtype" || !(filters.tax["type"] ?? []).isEmpty {
                    let options = query.facetOptions(field, taxonomy: taxonomy, filters)
                    if !options.isEmpty {
                        Section(Taxonomy.fieldLabel(field)) {
                            FlowLayout {
                                ForEach(options, id: \.value) { option in
                                    Chip(label: Taxonomy.valueLabel(field, option.value), count: option.count,
                                         hex: field == "colors" ? taxonomy.hex(option.value) : nil,
                                         isOn: filters.isOn(field, option.value)) {
                                        model.router.closetFilters.toggle(field, option.value)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            ForEach(Taxonomy.scaleFields, id: \.self) { field in
                Section(Taxonomy.fieldLabel(field)) {
                    let range = filters.range(field) ?? 1...5
                    Stepper("From \(range.lowerBound)", value: Binding(
                        get: { range.lowerBound },
                        set: { model.router.closetFilters.setRange(field, min($0, range.upperBound)...range.upperBound) }
                    ), in: 1...5)
                    Stepper("To \(range.upperBound)", value: Binding(
                        get: { range.upperBound },
                        set: { model.router.closetFilters.setRange(field, range.lowerBound...max($0, range.lowerBound)) }
                    ), in: 1...5)
                }
            }
        }
        .navigationTitle("Filters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Clear") { model.router.closetFilters.tax = [:] } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Show \(query.filtered(filters).count)") { dismiss() }.accessibilityIdentifier("filters-show")
            }
        }
    }
}

/// Move to bin / Change dry type / Change owner (bulkSheet).
struct BulkPickSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let field: String
    let ids: [String]
    var done: () -> Void

    var title: String {
        switch field {
        case ZoneType.washBin: "Move to bin"
        case ZoneType.dryType: "Change dry type"
        default: "Change owner"
        }
    }

    var body: some View {
        List {
            if field == "owner" {
                Button("No owner") { apply(.null, "No owner") }
                ForEach(model.store.meta.persons) { person in
                    Button { apply(.string(person.entityID), person.name) } label: {
                        Label(person.name, systemImage: "person.crop.circle")
                    }
                }
            } else {
                ForEach(field == ZoneType.washBin ? model.store.washBins : model.store.dryTypes) { zone in
                    Button { apply(.string(zone.id), zone.name) } label: {
                        HStack { ZoneDot(zone.color, size: 18); Text(zone.name) }
                    }
                }
            }
        }
        .tint(Hub.ink)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func apply(_ value: JSONValue, _ name: String) {
        let label = "\(title.lowercased()) for \(ids.count) garment\(ids.count == 1 ? "" : "s")"
        if field == "owner" {
            model.perform(.setField(ids, field: "owner", value: value), label: label)
        } else if let to = value.stringValue {
            model.perform(.reassign(field: field, to: to, garmentIDs: ids), label: label)
        }
        done()
        dismiss()
    }
}

/// Bulk "Set field…" (setFieldSheet). Values set by hand are locked.
struct SetFieldSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ids: [String]
    @State private var field: String?
    @State private var picked: [String] = []

    var body: some View {
        Form {
            if let field {
                Section {
                    FlowLayout {
                        ForEach(options(field), id: \.value) { option in
                            Chip(label: option.label, hex: option.hex, isOn: picked.contains(option.value)) {
                                if Taxonomy.listFields.contains(field) {
                                    if let i = picked.firstIndex(of: option.value) { picked.remove(at: i) } else { picked.append(option.value) }
                                } else {
                                    apply(field, single: option.value)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Applies to \(ids.count) garment\(ids.count == 1 ? "" : "s"). Values you set are locked: re-describing won't change them.")
                }
                if Taxonomy.listFields.contains(field) {
                    Button("Set \(picked.isEmpty ? "none" : "\(picked.count)")") { apply(field, list: picked) }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Section {
                    ForEach(Taxonomy.bulkSetFields, id: \.self) { f in
                        Button(Taxonomy.fieldLabel(f)) { field = f; picked = [] }.tint(Hub.ink)
                    }
                } footer: {
                    Text("Applies to \(ids.count) garment\(ids.count == 1 ? "" : "s").")
                }
            }
        }
        .navigationTitle(field.map(Taxonomy.fieldLabel) ?? "Set field…")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if field != nil { Button("Back") { field = nil } } else { Button("Cancel") { dismiss() } }
            }
        }
    }

    struct Option { var value: String; var label: String; var hex: String? }

    private func options(_ field: String) -> [Option] {
        let taxonomy = model.store.taxonomy
        switch field {
        case "uniform": return [Option(value: "true", label: "Uniform"), Option(value: "false", label: "Not uniform")]
        case "wear_for": return taxonomy.wearFor.map { Option(value: $0, label: Taxonomy.wearForLabel($0)) }
        case "colors": return taxonomy.colors.map { Option(value: $0.name, label: Taxonomy.valueLabel(field, $0.name), hex: $0.hex) }
        default: return taxonomy.options(field).map { Option(value: $0, label: Taxonomy.valueLabel(field, $0)) }
        }
    }

    private func apply(_ field: String, single: String? = nil, list: [String]? = nil) {
        let value: JSONValue
        if let list { value = JSONValue(list) } else if field == "uniform" { value = .bool(single == "true") } else if Taxonomy.scaleFields.contains(field) {
            value = JSONValue(Int(single ?? ""))
        } else { value = JSONValue(single) }
        model.perform(.setField(ids, field: field, value: value),
                      label: "setting \(Taxonomy.fieldLabel(field).lowercased()) on \(ids.count) garment\(ids.count == 1 ? "" : "s")")
        dismiss()
    }
}
