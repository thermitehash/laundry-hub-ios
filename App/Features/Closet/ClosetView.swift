import SwiftUI

/// Closet (closet.js): search, filter chips with counts, photo grid, Select mode.
struct ClosetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection = Set<String>()
    @State private var sheet: ClosetSheet?
    @State private var confirmDelete = false

    var query: ClosetQuery { model.store.query }

    var body: some View {
        @Bindable var router = model.router
        let filters = router.closetFilters
        let list = query.filtered(filters)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let step = filters.flow {
                    // closet.js: a removable "Yours · <step>" chip above the usual ones.
                    Chip(label: "Yours · \(step.label)", isOn: true) { router.closetFilters.flow = nil }
                        .accessibilityIdentifier("chip-flow")
                }
                chipRow(filters)
                if !filters.lifecycles.isEmpty { lifecycleChips(filters) }
                activeTaxChips(filters)
                let review = model.store.wardrobeEnabled ? list.filter(\.needsReview).count : 0
                Text("\(list.count) garment\(list.count == 1 ? "" : "s")\(review > 0 ? " · \(review) need review" : "")")
                    .font(.subheadline).foregroundStyle(Hub.muted)
                    .accessibilityIdentifier("closet-count")
                if filters.flow != nil, list.isEmpty {
                    HubCard {
                        Text("Nothing here right now").font(.headline).frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("flow-empty")
                } else if filters.flow == .drying {
                    // closet.js: Drying groups "Drying" and "To put away".
                    ForEach([("Drying", list.filter { !$0.isToPutAway }, "drying"),
                             ("To put away", list.filter(\.isToPutAway), "put-away")], id: \.2) { label, items, key in
                        if !items.isEmpty {
                            SectionLabel("\(label) · \(items.count)")
                                .accessibilityIdentifier("flow-group-\(key)")
                            grid(items, router: router)
                        }
                    }
                } else if list.isEmpty {
                    HubCard {
                        VStack(spacing: 8) {
                            Text("No garments match").font(.headline)
                            Button("Clear filters") { router.closetFilters = ClosetFilters() }.buttonStyle(.bordered)
                        }.frame(maxWidth: .infinity)
                    }
                } else {
                    grid(list, router: router)
                }
                if filters.flow != nil, let untracked = model.store.flowCounts?.untracked, untracked > 0 {
                    Text("\(untracked) garment\(untracked == 1 ? "" : "s") without a tracked state \(untracked == 1 ? "isn't" : "aren't") shown.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                        .accessibilityIdentifier("flow-untracked")
                }
            }
            .padding(Hub.Space.s4)
            .padding(.bottom, router.closetSelecting ? 140 : 0)
        }
        .background(Hub.surface)
        .navigationTitle(filters.flow?.label ?? "Closet")
        .searchable(text: $router.closetFilters.query, prompt: model.store.wardrobeEnabled ? "Search “navy long sleeve”" : "Search name, tag or notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if filters.flow != nil {
                    // closet.js `flowBack`: drop the flow filter and go back to Home.
                    Button {
                        router.closetFilters.flow = nil
                        router.tab = .home
                    } label: {
                        // Text and icon together, like the panel's "‹ Home" (a Label shows only its icon here).
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("Home")
                        }
                        .fixedSize()
                    }
                    .accessibilityLabel("Home")
                    .accessibilityIdentifier("flow-home")
                } else if model.permissions.canBulkEdit {
                    Button(router.closetSelecting ? "Done" : "Select") {
                        router.closetSelecting.toggle()
                        selection.removeAll()
                    }
                    .accessibilityIdentifier("select")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if router.closetSelecting { selectionBar(list) }
        }
        .sheet(item: $sheet) { sheet in
            NavigationStack {
                switch sheet {
                case .filters: FilterSheet()
                case .bulk(let field): BulkPickSheet(field: field, ids: Array(selection)) { selection.removeAll() }
                case .setField: SetFieldSheet(ids: Array(selection))
                }
            }
            .presentationDetents([.large])
            .scanButton()
        }
        .confirmationDialog("Delete \(selection.count) garment\(selection.count == 1 ? "" : "s")?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteSelected() }
        } message: {
            Text("Their tags become unknown again. This can't be undone.")
        }
        .navigationDestination(isPresented: $router.showPurchases) { PurchasesView() }
        .navigationDestination(isPresented: $router.showTryons) { TryonsView() }
        .refreshable { await model.engine?.refresh() }
    }

    private func grid(_ items: [Garment], router: Router) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(items) { garment in
                if router.closetSelecting {
                    Button { toggle(garment.id) } label: {
                        GarmentCard(garment: garment, selecting: true, selected: selection.contains(garment.id))
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink(value: GarmentRoute(id: garment.id)) { GarmentCard(garment: garment) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 150), spacing: 12)]
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    // MARK: Chips

    @ViewBuilder private func chipRow(_ f: ClosetFilters) -> some View {
        let store = model.store
        let owners = Array(Set(store.garments.compactMap(\.owner))).sorted()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // First chip: the purchase inbox, with its count.
                if model.permissions.canSeePurchaseInbox {
                    Chip(label: "Purchases", count: store.purchasesToReview(for: model.permissions).count) { model.router.openPurchases() }
                        .accessibilityIdentifier("chip-purchases")
                }
                // v0.3.7: opens the one-screen confirm list.
                if model.permissions.hasCareSuggest, !store.careToConfirm.isEmpty {
                    Chip(label: "Care to confirm", count: store.careToConfirm.count) {
                        model.router.closetPath.append(CareConfirmRoute())
                    }
                    .accessibilityIdentifier("chip-care")
                }
                if model.permissions.isAdmin {
                    countedChip("owner", ClosetFilters.noOwner, label: "No owner", f)
                        .accessibilityIdentifier("chip-no-owner")
                    ForEach(owners, id: \.self) { owner in
                        countedChip("owner", owner, label: store.personName(owner), f)
                    }
                }
                ForEach(store.closets) { closet in
                    countedChip("location", closet.id, label: closet.name, f)
                }
                ForEach(LocationKey.allCases.filter { !$0.isCloset && ($0 != .toPutAway || model.permissions.hasLoads) }) { location in
                    countedChip("location", location.rawValue, label: location.label, f)
                }
                ForEach(store.washBins) { bin in
                    countedChip("bin", bin.id, label: bin.name, dot: bin.color, f)
                }
                if store.wardrobeEnabled {
                    if model.permissions.hasUntagged {
                        Chip(label: "No tag", count: store.garments.filter { $0.isActive && !$0.isTagged }.count, isOn: f.tagged == false) {
                            model.router.closetFilters.tagged = f.tagged == false ? nil : false
                        }
                        .accessibilityIdentifier("chip-no-tag")
                        Chip(label: "Tagged", isOn: f.tagged == true) {
                            model.router.closetFilters.tagged = f.tagged == true ? nil : true
                        }
                        .accessibilityIdentifier("chip-tagged")
                    }
                    Chip(label: "Needs photo", isOn: f.needsPhoto) { model.router.closetFilters.needsPhoto.toggle() }
                    Chip(label: "Needs review", isOn: f.needsReview) { model.router.closetFilters.needsReview.toggle() }
                    Button { sheet = .filters } label: {
                        Label(f.activeTaxCount > 0 ? "Filters · \(f.activeTaxCount)" : "Filters", systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .foregroundStyle(f.activeTaxCount > 0 ? Hub.onAccent : Hub.ink)
                            .background(f.activeTaxCount > 0 ? Hub.accent : Hub.card, in: Capsule())
                            .overlay(Capsule().strokeBorder(f.activeTaxCount > 0 ? .clear : Hub.borderStrong))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chip-filters")
                }
                // v0.3.2: Tried & returned (closet.js `toggleTryons`).
                if model.permissions.hasTryons {
                    let count = model.store.meta.tryons.values.reduce(0) { $0 + $1.count }
                    Chip(label: "Tried & returned", count: count > 0 ? count : nil) { model.router.openTryons() }
                        .accessibilityIdentifier("chip-tryons")
                }
                if store.garments.contains(where: { !$0.isActive }) {
                    Chip(label: "Archived", isOn: f.archived || !f.lifecycles.isEmpty) {
                        let on = f.archived || !f.lifecycles.isEmpty
                        var next = model.router.closetFilters
                        next.archived = !on
                        next.lifecycles = on ? [] : ClosetFilters.archivedOnly.lifecycles
                        model.router.closetFilters = next
                    }
                    .accessibilityIdentifier("chip-archived")
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    /// Archived: donated / sold / for sale / returned (and stored).
    private func lifecycleChips(_ f: ClosetFilters) -> some View {
        let all = Lifecycle.archived + [.stored]
        let onlyOne = f.lifecycles.count == 1
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(all) { value in
                    let count = model.store.garments.filter { $0.lifecycle == value.rawValue }.count
                    Chip(label: value.label, count: count, isOn: onlyOne && f.lifecycles == [value.rawValue], clears: false) {
                        // Tap one to see only it; tap it again for all archived.
                        model.router.closetFilters.lifecycles = onlyOne && f.lifecycles == [value.rawValue]
                            ? ClosetFilters.archivedOnly.lifecycles : [value.rawValue]
                    }
                    .accessibilityIdentifier("chip-lifecycle-\(value.rawValue)")
                }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private func countedChip(_ field: String, _ value: String, label: String, dot: [Int]? = nil, _ f: ClosetFilters) -> some View {
        let count = query.count(field, value, f)
        let on = f.isOn(field, value)
        if count > 0 || on {
            Chip(label: label, count: count, dot: dot, isOn: on) { model.router.closetFilters.toggle(field, value) }
        }
    }

    @ViewBuilder private func activeTaxChips(_ f: ClosetFilters) -> some View {
        let active = f.tax.sorted { $0.key < $1.key }.flatMap { field, values in
            Taxonomy.scaleFields.contains(field) ? [(field, values.first ?? "")] : values.map { (field, $0) }
        }
        if !active.isEmpty {
            FlowLayout {
                ForEach(active, id: \.1) { field, value in
                    let label = Taxonomy.scaleFields.contains(field)
                        ? "\(Taxonomy.fieldLabel(field)) \(value.replacingOccurrences(of: "-", with: "–"))"
                        : "\(Taxonomy.fieldLabel(field)): \(Taxonomy.valueLabel(field, value))"
                    Chip(label: label, isOn: true) {
                        if Taxonomy.scaleFields.contains(field) { model.router.closetFilters.tax[field] = nil } else {
                            model.router.closetFilters.toggle(field, value)
                        }
                    }
                }
            }
            .accessibilityLabel("Active filters")
        }
    }

    // MARK: Select mode

    private func selectionBar(_ list: [Garment]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(selection.count) selected").font(.headline)
                Spacer()
                Button("Select all in this filter") { selection = Set(list.map(\.id)) }.font(.subheadline)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    bulkButton("Move to bin", "tray.and.arrow.down") { sheet = .bulk(ZoneType.washBin) }
                    bulkButton("Change dry type", "wind") { sheet = .bulk(ZoneType.dryType) }
                    bulkButton("Change owner", "person") { sheet = .bulk("owner") }
                    if model.store.wardrobeEnabled { bulkButton("Set field…", "slider.horizontal.3") { sheet = .setField } }
                    if model.permissions.canDelete {
                        bulkButton("Delete", "trash", role: .destructive) { confirmDelete = true }
                    }
                }
            }
        }
        .padding(Hub.Space.s4)
        .padding(.bottom, 20)  // clear of the raised Scan button
        .background(.regularMaterial)
        .disabled(selection.isEmpty)
    }

    private func bulkButton(_ title: String, _ symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol).frame(minHeight: Hub.touch)
        }
        .buttonStyle(.bordered)
        .tint(role == .destructive ? Hub.problem : Hub.accent)
    }

    private func deleteSelected() {
        for id in selection {
            let name = model.store.garment(id)?.name ?? "garment"
            model.perform(.deleteGarment(id), label: "deleting \(name)")
        }
        selection.removeAll()
        model.router.closetSelecting = false
    }
}

enum ClosetSheet: Identifiable, Hashable {
    case filters, bulk(String), setField
    var id: String {
        switch self {
        case .filters: "filters"
        case .bulk(let f): "bulk-\(f)"
        case .setField: "setField"
        }
    }
}
