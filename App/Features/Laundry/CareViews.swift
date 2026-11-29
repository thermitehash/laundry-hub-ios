import SwiftUI

/// "Confirm care" on Closet cards (closet.js `care-badge`).
struct ConfirmCareBadge: View {
    let garment: Garment

    var body: some View {
        if garment.v3.careToConfirm {
            Text("Confirm care")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(Hub.warn)
                .background(Hub.warnTint, in: Capsule())
                .accessibilityIdentifier("care-badge")
        }
    }
}

/// Bin and dry-type chips for one garment (the bulk rows and the garment's Change).
struct CareChips: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @Binding var washBin: String?
    @Binding var dryType: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(CareField.washBin, zones: model.store.washBins, selection: $washBin, current: garment.washBin)
            row(CareField.dryType, zones: model.store.dryTypes, selection: $dryType, current: garment.dryType)
        }
    }

    private func row(_ field: CareField, zones: [Zone], selection: Binding<String?>, current: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(zones) { zone in
                    Chip(label: zone.name, dot: zone.color, isOn: (selection.wrappedValue ?? current) == zone.id, clears: false) {
                        selection.wrappedValue = zone.id == current ? nil : zone.id
                    }
                    .accessibilityIdentifier("care-chip-\(garment.id)-\(zone.id)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(field.label)
    }
}

/// detail.js careFields: "Wash bin: Darks (suggested)  Right" / "Dry type: Hang rod ✓".
struct CareFieldRows: View {
    @Environment(AppModel.self) private var model
    let garment: Garment

    var body: some View {
        let done = garment.v3.careDone
        VStack(alignment: .leading, spacing: 4) {
            row(.washBin, zone: garment.washBin, confirmed: done.washBin)
            row(.dryType, zone: garment.dryType, confirmed: done.dryType)
        }
    }

    @ViewBuilder private func row(_ field: CareField, zone: String, confirmed: Bool) -> some View {
        HStack {
            Text("\(field.label): \(model.store.zoneName(zone))\(confirmed ? " ✓" : " (suggested)")")
                .font(.subheadline).foregroundStyle(Hub.muted)
            Spacer(minLength: 4)
            // One field at a time needs 0.3.8 (`care_fields`).
            if !confirmed, model.permissions.hasCareFields, model.permissions.canConfirmCare(garment) {
                Button("Right") { model.confirmCare(garment, fields: [field]) }
                    .buttonStyle(.small)
                    .accessibilityIdentifier("care-right-\(field.rawValue)")
            }
        }
    }
}

/// detail.js careCard: "Darks · Hang rod — right?" while care is still a suggestion.
struct CareCard: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var changing = false
    @State private var later = false
    @State private var washBin: String?
    @State private var dryType: String?

    var body: some View {
        if garment.v3.careToConfirm, model.permissions.hasCareSuggest, !later {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(model.careLabel(garment)) — right?").font(.headline)
                        .accessibilityIdentifier("care-question")
                    if let suggestion = garment.v3.careSuggestion {
                        Text(suggestion.detailText).font(.footnote).foregroundStyle(Hub.muted)
                    }
                    if changing {
                        CareChips(garment: garment, washBin: $washBin, dryType: $dryType)
                        HStack {
                            Button("Save") {
                                model.confirmCare(garment, washBin: washBin, dryType: dryType)
                                changing = false
                            }
                            .buttonStyle(.smallProminent)
                            .accessibilityIdentifier("care-save")
                            Button("Cancel") { changing = false; washBin = nil; dryType = nil }.buttonStyle(.small)
                        }
                    } else {
                        CareFieldRows(garment: garment)
                        if model.permissions.canConfirmCare(garment) {
                            HStack {
                                Button("Yes") { model.confirmCare(garment) }
                                    .buttonStyle(.smallProminent)
                                    .accessibilityIdentifier("care-yes")
                                Button("Change") { changing = true }
                                    .buttonStyle(.small)
                                    .accessibilityIdentifier("care-change")
                                Button("Decide later") { later = true }
                                    .font(.subheadline)
                                    .accessibilityIdentifier("care-later")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("care-card")
        }
    }
}

/// closet.js careConfirmView: one screen, photo + suggestion + quick chips per row,
/// and "Accept all suggestions" for the ones Laundry Hub is sure about.
struct CareConfirmView: View {
    @Environment(AppModel.self) private var model
    @State private var picks: [String: (washBin: String?, dryType: String?)] = [:]
    @State private var busy = false

    var rows: [Garment] { model.store.careToConfirm.sorted { $0.name < $1.name } }
    var sure: Int { rows.filter { $0.v3.careSuggestion?.isSure == true }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s3) {
                if rows.isEmpty {
                    ContentUnavailableView {
                        Label("All care confirmed", systemImage: "checkmark.seal")
                    } description: {
                        Text("New garments get a suggested wash bin and dry type; confirm them here or when they first reach the laundry.")
                    }
                    .accessibilityIdentifier("care-all-confirmed")
                } else {
                    HStack {
                        Text("\(rows.count) to confirm · \(sure) suggested with high confidence")
                            .font(.subheadline).foregroundStyle(Hub.muted)
                        Spacer(minLength: 0)
                    }
                    if sure > 0 {
                        Button {
                            Task {
                                busy = true
                                await model.bulkConfirmCare(items: [], acceptHigh: true)
                                busy = false
                            }
                        } label: {
                            Text("Accept all suggestions (\(sure))").frame(maxWidth: .infinity, minHeight: Hub.touch)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                        .accessibilityIdentifier("care-accept-all")
                    }
                    ForEach(rows) { garment in row(garment) }
                }
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Care to confirm")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("care-confirm")
    }

    private func row(_ garment: Garment) -> some View {
        let pick = picks[garment.id]
        let picked = pick.map { $0.washBin != nil || $0.dryType != nil } ?? false
        return HubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GarmentPhoto(garment: garment)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(garment.name).font(.headline)
                        Text(garment.v3.careSuggestion?.rowText ?? "Suggested: \(model.careLabel(garment))")
                            .font(.footnote).foregroundStyle(Hub.muted)
                    }
                    Spacer(minLength: 4)
                    Button(picked ? "Save" : "Accept") {
                        Task {
                            await model.bulkConfirmCare(items: [(garment.id, pick?.washBin, pick?.dryType)], acceptHigh: false)
                            picks[garment.id] = nil
                        }
                    }
                    .buttonStyle(.smallProminent)
                    .accessibilityIdentifier("care-row-\(garment.id)")
                }
                CareChips(garment: garment,
                          washBin: Binding(get: { picks[garment.id]?.washBin },
                                           set: { picks[garment.id] = ($0, picks[garment.id]?.dryType) }),
                          dryType: Binding(get: { picks[garment.id]?.dryType },
                                           set: { picks[garment.id] = (picks[garment.id]?.washBin, $0) }))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Settings → Care rules (delete is admin-only).
struct CareRulesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let rules = model.store.meta.careRules
        Section {
            if rules.isEmpty {
                Text("When you change a suggested wash bin or dry type, Laundry Hub remembers it for similar garments. Those rules show up here.")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
            ForEach(rules) { rule in
                HStack {
                    Text(rule.text)
                    Spacer(minLength: 4)
                    Text("\(rule.uses)×").font(.footnote).foregroundStyle(Hub.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("care-rule-\(rule.id)")
                .swipeActions {
                    if model.permissions.canDeleteCareRules {
                        Button("Delete", role: .destructive) { Task { await model.deleteCareRule(rule) } }
                    }
                }
                .contextMenu {
                    if model.permissions.canDeleteCareRules {
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.deleteCareRule(rule) } }
                    }
                }
            }
        } header: {
            Text("Care rules")
        } footer: {
            if model.permissions.canDeleteCareRules, !rules.isEmpty { Text("Swipe a rule to delete it.") }
        }
    }
}
