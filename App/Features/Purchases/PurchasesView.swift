import SwiftUI

/// The purchase inbox (closet.js purchasesInbox). Nothing is matched automatically.
/// Swipe right to match, left to dismiss; Review steps through cards one at a time.
/// Groups (quantity, history, split/merge) and assignment appear only when the
/// server lists `purchase_groups` / `purchase_assign`.
struct PurchasesView: View {
    @Environment(AppModel.self) private var model
    @State private var archived = false
    @State private var matching: PurchaseCard?
    @State private var checking = false
    @State private var filter: OwnerFilter = .all
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var assigningSelection = false
    @State private var whose: PurchaseCard?
    /// 1.7: the card under review (its own Review button, photo or title).
    @State private var reviewing: PurchaseCard?

    enum OwnerFilter: Hashable { case all, unassigned, person(String) }

    var body: some View {
        @Bindable var router = model.router
        let permissions = model.permissions
        let cards = visibleCards
        List {
            headerSection
            if permissions.hasPurchaseAssign, !archived, permissions.isAdmin { filterSection }
            if !archived, let offers = model.store.meta.purchases?.uniformOffers, !offers.isEmpty, permissions.isAdmin {
                uniformSection(offers)
            }
            Section {
                if cards.isEmpty { empty }
                ForEach(cards) { card in
                    row(card)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("From the order emails of the stores you chose. Nothing is matched automatically.")
                    if !archived { Text("Swipe right to match a card, left to dismiss it.") }
                    capabilityNotes
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Purchases")
        .toolbar { toolbar(cards) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting { selectionBar }
        }
        .whoseWasThis($whose)
        .sheet(item: $matching) { card in
            NavigationStack { MatchPicker(card: card) }.scanButton()
        }
        .sheet(isPresented: $assigningSelection) {
            NavigationStack {
                OwnerPicker(title: "Assign \(selection.count) purchase\(selection.count == 1 ? "" : "s")", current: nil) { owner in
                    model.perform(.assignPurchases(Array(selection), owner: owner), label: "assigning purchases")
                    selection.removeAll()
                    selecting = false
                }
            }
            .presentationDetents([.large])
            .scanButton()
        }
        .fullScreenCover(item: $reviewing) { card in
            PurchaseCardReview(card: card, isMember: !permissions.isAdmin, me: model.store.meta.me)
                .scanButton(band: true)
        }
        .fullScreenCover(isPresented: $router.reviewingPurchases) {
            PurchaseReview(cards: model.store.purchasesToReview(for: permissions))
                .scanButton()
        }
        .refreshable { await model.engine?.refresh(full: true) }
        .accessibilityIdentifier("purchases")
    }

    // MARK: Data

    private var visibleCards: [PurchaseCard] {
        let store = model.store
        let base = archived ? store.archivedCards : store.purchasesToReview(for: model.permissions)
        switch filter {
        case .all: return base
        case .unassigned: return base.filter { $0.owner == nil }
        case .person(let id): return base.filter { $0.owner == id }
        }
    }

    // MARK: Sections

    private var headerSection: some View {
        let store = model.store
        let status = store.meta.purchases
        return Section {
            Picker("View", selection: $archived) {
                Text("To review · \(store.purchasesToReview(for: model.permissions).count)").tag(false)
                if model.permissions.isAdmin || model.permissions.hasPurchaseAssign {
                    Text("Archived · \(store.archivedCards.count)").tag(true)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            if model.permissions.isAdmin {
                HStack {
                    if status?.connected == true {
                        Text("Checked \(Format.ago(status?.lastCheck))\(status?.lastError.map { " · last problem: \($0)" } ?? "")")
                    } else {
                        Text("Purchase emails aren't connected. Connect them in Laundry Hub → Configure → Purchase emails.")
                    }
                    Spacer()
                    if status?.connected == true, !archived {
                        Button(checking ? "Checking…" : "Check now") { Task { await check() } }.disabled(checking)
                    }
                }
                .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
    }

    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(label: "All", isOn: filter == .all) { filter = .all }
                    Chip(label: "Unassigned", isOn: filter == .unassigned) { filter = .unassigned }
                    ForEach(model.store.meta.persons) { person in
                        Chip(label: person.name, isOn: filter == .person(person.entityID)) { filter = .person(person.entityID) }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("purchase-filters")
        }
    }

    private func uniformSection(_ offers: [UniformOffer]) -> some View {
        Section("Uniform") {
            ForEach(offers) { offer in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(offer.count) matched garment\(offer.count == 1 ? "" : "s") from \(offer.store) \(offer.count == 1 ? "isn't" : "aren't") marked as uniform.")
                    HStack {
                        Button("Mark as uniform") {
                            model.perform(.uniformOffer(storeKey: offer.storeKey, accept: true), label: "marking \(offer.store) garments as uniform")
                            Task { await model.engine?.refresh(full: true) }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("No thanks") {
                            model.perform(.uniformOffer(storeKey: offer.storeKey, accept: false), label: "the uniform offer")
                            Task { await model.engine?.refresh(full: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        ContentUnavailableView(archived ? "Nothing archived" : "Nothing to review", systemImage: "bag",
                               description: Text(archived ? "Dismissed cards and cards archived after a while show up here."
                                                 : model.permissions.isAdmin ? "New orders from the stores you chose show up here."
                                                 : "Purchases an admin assigns to you show up here."))
    }

    @ViewBuilder private var capabilityNotes: some View {
        let permissions = model.permissions
        if permissions.isAdmin, !permissions.hasPurchaseGroups {
            NeedsVersionNote(feature: "Quantities, purchase history and split/merge", capability: Capability.purchaseGroups)
        }
        if permissions.isAdmin, !permissions.hasPurchaseAssign {
            NeedsVersionNote(feature: "Assigning purchases to people", capability: Capability.purchaseAssign)
        }
        if permissions.isAdmin, !permissions.hasPurchasePrefill, !archived {
            NeedsVersionNote(feature: "Reviewing one purchase at a time, prefilled from the email", capability: Capability.purchasePrefill)
                .accessibilityIdentifier("review-needs-version")
        }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ card: PurchaseCard) -> some View {
        let permissions = model.permissions
        let canMatch = permissions.allows(.matchPurchase(card: card.id, garment: ""), card: card)
        HStack(alignment: .top, spacing: 10) {
            if selecting {
                Image(systemName: selection.contains(card.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selection.contains(card.id) ? Hub.accent : Hub.muted)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
            InboxCard(card: card, archived: archived, onMatch: canMatch ? { matching = card } : nil,
                      onReview: !archived && !selecting && permissions.canReviewCard(card) ? { reviewing = card } : nil)
        }
        .contentShape(Rectangle())
        .onTapGesture { if selecting { toggle(card.id) } }
        .accessibilityAddTraits(selecting && selection.contains(card.id) ? .isSelected : [])
        // Right swipe reveals Match (and New garment); no full-swipe action, so it never guesses.
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !archived, canMatch {
                Button { matching = card } label: { Label("Match", systemImage: "link") }.tint(Hub.accent)
            }
            if !archived, permissions.canNewGarmentFromCard(card) {
                Button { Task { await model.newGarment(from: card) } } label: { Label("New garment", systemImage: "plus") }.tint(Hub.ok)
            } else if !archived, permissions.canUseAddFlow {
                Button { model.router.add(fromCard: card) } label: { Label("New garment", systemImage: "plus") }.tint(Hub.ok)
            }
            if !archived, permissions.canTryOnReturn(card) {
                Button {
                    if model.needsWhoseWasThis(card) { whose = card } else { model.triedReturning(card) }
                } label: { Label("Tried — returning", systemImage: Hub.Icon.return) }
                    .tint(Hub.warn)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if archived, permissions.isAdmin {
                Button { model.perform(.restorePurchase(card.id), label: "restoring \(card.name)") } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
                .tint(Hub.accent)
            } else if !archived, permissions.allows(.dismissPurchase(card.id), card: card) {
                Button(role: .destructive) { model.perform(.dismissPurchase(card.id), label: "dismissing \(card.name)") } label: {
                    Label("Dismiss", systemImage: "xmark")
                }
                Button { model.perform(.dismissPurchase(card.id, notClothing: true), label: "\(card.name) (not clothing)") } label: {
                    Label("Not clothing", systemImage: "tshirt.slash")
                }
                .tint(Hub.warn)
            }
        }
        .accessibilityAction(named: "Match") { if canMatch { matching = card } }
        .accessibilityAction(named: "Dismiss") {
            if !archived, permissions.allows(.dismissPurchase(card.id), card: card) {
                model.perform(.dismissPurchase(card.id), label: "dismissing \(card.name)")
            }
        }
    }

    // MARK: Toolbar and selection

    @ToolbarContentBuilder private func toolbar(_ cards: [PurchaseCard]) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if !archived, !cards.isEmpty {
                Button("Review") { model.router.reviewingPurchases = true }
                    .accessibilityIdentifier("purchases-review")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !archived, model.permissions.isAdmin, (model.permissions.hasPurchaseAssign || model.permissions.hasPurchaseGroups) {
                Button(selecting ? "Done" : "Select") {
                    selecting.toggle()
                    selection.removeAll()
                }
                .accessibilityIdentifier("purchases-select")
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text("\(selection.count) selected").font(.subheadline.weight(.semibold))
            Spacer()
            if model.permissions.canAssignPurchases {
                Button("Assign to…") { assigningSelection = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("purchases-assign")
            }
            if model.permissions.canEditPurchaseGroups {
                Button("Merge") {
                    let ordered = visibleCards.map(\.id).filter(selection.contains)
                    guard ordered.count == 2 else { return }
                    model.perform(.mergePurchases(ordered[0], ordered[1]), label: "merging two purchases")
                    selection.removeAll()
                    selecting = false
                }
                .buttonStyle(.bordered)
                .disabled(selection.count != 2)
                .accessibilityHint("Select exactly two purchases of the same item")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .padding(.bottom, ScanFabMetrics.reserved - 20)
        .background(.bar)
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func check() async {
        checking = true
        if let result = await model.call(.checkPurchases, timeout: .seconds(120)) {
            let new = result["new_cards"]?.intValue ?? 0
            let updated = result["updated_cards"]?.intValue ?? 0
            model.store.addBanner(Banner(kind: .info, message: result["skipped"]?.boolValue == true
                ? "A check is already running" : "\(new) new, \(updated) updated"))
            await model.engine?.refresh(full: true)
        }
        checking = false
    }
}

/// One inbox card: big photo, name, store/date/price, colour/size/cut/brand,
/// and (when the server has them) owner, quantity and history.
struct InboxCard: View {
    @Environment(AppModel.self) private var model
    let card: PurchaseCard
    var archived = false
    var onMatch: (() -> Void)?
    /// 1.7 (0.3.16): opens the review of this one card (the Review button, photo or title).
    var onReview: (() -> Void)?
    @State private var showHistory = false
    @State private var pickingOwner = false
    @State private var splitting = false
    @State private var whose: PurchaseCard?

    var body: some View {
        let permissions = model.permissions
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                reviewTap {
                    CardPhoto(card: card)
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .accessibilityHidden(onReview == nil)
                .accessibilityLabel("Photo of \(card.name)")
                .accessibilityIdentifier("purchase-photo-\(card.id)")
                VStack(alignment: .leading, spacing: 4) {
                    reviewTap { Text(card.name).font(.headline).foregroundStyle(Hub.ink).multilineTextAlignment(.leading) }
                        .accessibilityIdentifier("purchase-title-\(card.id)")
                    let fitLine = card.fit.map { $0.capitalized } ?? card.cut
                    let details = [card.brand, card.color, card.size, card.sizeCut?.capitalized, fitLine]
                        .compactMap { $0?.isEmpty == false ? $0 : nil }
                    if !details.isEmpty {
                        Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(Hub.muted)
                    }
                    Text([card.store, card.orderDate.map(Format.day), Format.money(card.unitPrice, card.currency)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Hub.muted)
                    if card.units > 1, !permissions.hasPurchaseGroups {
                        Text("×\(card.units)").font(.footnote.weight(.semibold)).foregroundStyle(Hub.accent)
                    }
                }
                Spacer(minLength: 0)
            }
            // v0.3.2: an earlier try-on, the brand's size notes, and Tried — returning.
            if let onReview {
                Button("Review", action: onReview)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityLabel("Review \(card.name)")
                    .accessibilityHint("Whose it is, its details and care, then add it to the closet")
                    .accessibilityIdentifier("review-card-\(card.id)")
            }
            if let tried = card.triedBefore { TriedBeforeBadge(tried: tried) }
            if let brand = card.brand {
                let notes = model.store.meta.tryons.values.flatMap { $0.notes(forBrand: brand) }
                if !notes.isEmpty, card.triedBefore == nil { SizeNotesBadge(brand: brand, notes: notes) }
            }
            if !archived, permissions.canTryOnReturn(card) {
                Button("Tried — returning") {
                    if model.needsWhoseWasThis(card) { whose = card } else { model.triedReturning(card) }
                }
                .buttonStyle(.small)
                .accessibilityIdentifier("tried-returning-\(card.id)")
            } else if !archived, permissions.isAdmin, permissions.needsAssignBeforeTryOn(card) {
                // Before 0.3.9 the server files a try-on under the card's person.
                Text("Tried — returning: Assign it first").font(.footnote).foregroundStyle(Hub.muted)
                    .accessibilityIdentifier("tryon-assign-first-\(card.id)")
            }
            if permissions.hasPurchaseAssign { ownerRow }
            if permissions.hasPurchaseGroups { groupRow }
            if archived {
                Text("\(card.status == "not_clothing" ? "Not clothing" : card.status == "dismissed" ? "Dismissed" : "Archived") \(Format.ago(card.statusChanged))")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("purchase-\(card.id)")
        .whoseWasThis($whose)
        .sheet(isPresented: $pickingOwner) {
            NavigationStack {
                OwnerPicker(title: "Who is it for?", current: card.owner) { owner in
                    model.perform(.assignPurchases([card.id], owner: owner), label: "assigning \(card.name)")
                }
            }
            .presentationDetents([.large])
            .scanButton()
        }
        .confirmationDialog("Move a purchase to its own card", isPresented: $splitting, titleVisibility: .visible) {
            ForEach(card.history) { line in
                Button([line.orderDate.map(Format.day), line.store, line.quantity.map { "×\($0)" }].compactMap { $0 }.joined(separator: " · ")) {
                    model.perform(.splitPurchase(card.id, purchaseID: line.id), label: "splitting \(card.name)")
                }
            }
        }
    }

    /// The photo and title open the review when it's offered; otherwise they're plain.
    @ViewBuilder private func reviewTap<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        if let onReview {
            Button(action: onReview, label: label)
                .buttonStyle(.plain)
                .accessibilityHint("Opens the review of this purchase")
        } else {
            label()
        }
    }

    @ViewBuilder private var ownerRow: some View {
        let store = model.store
        HStack(spacing: 8) {
            Button {
                if model.permissions.canAssignPurchases { pickingOwner = true }
            } label: {
                HStack(spacing: 6) {
                    if let owner = card.owner {
                        InitialsTile(name: store.personName(owner), color: [42, 122, 120])
                            .frame(width: 22, height: 22).clipShape(Circle())
                        Text(store.personName(owner))
                    } else {
                        Image(systemName: "person.crop.circle.badge.plus")
                        Text("Unassigned")
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Hub.accentTint, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!model.permissions.canAssignPurchases)
            .accessibilityLabel(card.owner.map { "For \(store.personName($0))" } ?? "Unassigned")
            .accessibilityHint(model.permissions.canAssignPurchases ? "Choose who it's for" : "")
            if let suggested = card.suggestedOwner, card.owner == nil, model.permissions.canAssignPurchases {
                Button("Suggested: \(store.personName(suggested))") {
                    model.perform(.assignPurchases([card.id], owner: suggested), label: "assigning \(card.name)")
                }
                .font(.subheadline)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private var groupRow: some View {
        let editable = model.permissions.canEditPurchaseGroups && !archived
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if editable {
                    // Can't go below the units already matched (server: quantity_too_low).
                    Stepper(value: Binding(get: { card.units }, set: { new in
                        model.perform(.setPurchaseQuantity(card.id, max(max(1, card.matchedUnits), new)), label: "the quantity of \(card.name)")
                    }), in: max(1, card.matchedUnits)...999) {
                        quantityLabel
                    }
                    .fixedSize()
                } else {
                    quantityLabel
                }
                Spacer(minLength: 0)
                if editable, card.quantityLocked {
                    Button("Recount") { model.perform(.setPurchaseQuantity(card.id, nil), label: "recounting \(card.name)") }
                        .buttonStyle(.bordered).controlSize(.small)
                        .accessibilityHint("Unlocks the quantity and counts it from the order emails again")
                }
                if editable, card.history.count > 1, card.matches.isEmpty {
                    Button("Split") { splitting = true }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            if card.units > 1 || card.matchedUnits > 0 {
                Text("\(card.matchedUnits) of \(card.units) matched\(card.dismissedUnits > 0 ? " · \(card.dismissedUnits) dismissed" : "")")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
            if !card.history.isEmpty {
                DisclosureGroup(isExpanded: $showHistory) {
                    // The server lists history oldest first; newest first reads better.
                    ForEach(card.history.reversed()) { entry in
                        HStack {
                            Text(entry.orderDate.map(Format.day) ?? "—")
                            Spacer()
                            Text([entry.store, entry.quantity.map { "×\($0)" }, Format.money(entry.unitPrice, entry.currency)]
                                .compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(Hub.muted)
                        }
                        .font(.footnote)
                    }
                } label: {
                    Text("Purchase history · \(card.history.count)").font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private var quantityLabel: some View {
        HStack(spacing: 4) {
            Text("×\(card.units)").font(.headline).monospacedDigit()
            if card.quantityLocked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(Hub.muted)
                    .accessibilityLabel("set by hand")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Quantity \(card.units)\(card.quantityLocked ? ", set by hand" : "")")
    }
}

/// Review mode: one card at a time with big buttons.
struct PurchaseReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let cards: [PurchaseCard]
    @State private var index = 0
    @State private var matching: PurchaseCard?
    @State private var whose: PurchaseCard?

    var body: some View {
        NavigationStack {
            Group {
                if index < cards.count {
                    let card = model.store.purchaseCard(cards[index].id) ?? cards[index]
                    ScrollView {
                        VStack(alignment: .leading, spacing: Hub.Space.s4) {
                            Text("\(index + 1) of \(cards.count)").font(.subheadline).foregroundStyle(Hub.muted)
                            CardPhoto(card: card)
                                .frame(maxWidth: .infinity).frame(height: 280)
                                .clipShape(RoundedRectangle(cornerRadius: Hub.radiusCard))
                            InboxCard(card: card)
                            actions(card)
                        }
                        .padding(Hub.Space.s4)
                    }
                } else {
                    ContentUnavailableView("All reviewed", systemImage: "checkmark.circle",
                                           description: Text("Nothing else is waiting."))
                }
            }
            .background(Hub.surface)
            .navigationTitle("Review purchases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .whoseWasThis($whose) { next() }
            .sheet(item: $matching) { card in
                NavigationStack { MatchPicker(card: card) { next() } }.scanButton()
            }
        }
        .accessibilityIdentifier("purchase-review")
    }

    @ViewBuilder private func actions(_ card: PurchaseCard) -> some View {
        let permissions = model.permissions
        VStack(spacing: 10) {
            if permissions.allows(.matchPurchase(card: card.id, garment: ""), card: card) {
                bigButton(card.unmatchedUnits > 1 ? "Match one (\(card.unmatchedUnits) left)" : "Match to a garment",
                          symbol: "link", prominent: true) { matching = card }
            }
            if permissions.canNewGarmentFromCard(card) {
                // v0.3.7: no bin needed; Laundry Hub suggests care (toast with Change).
                bigButton("New garment from this", symbol: "plus") {
                    Task { await model.newGarment(from: card) }
                    next()
                }
                .accessibilityIdentifier("review-new-garment")
                bigButton("New garment · decide care later", symbol: "clock") {
                    Task { await model.newGarment(from: card, care: .later) }
                    next()
                }
                .accessibilityIdentifier("review-new-garment-later")
            } else if permissions.canUseAddFlow {
                bigButton("New garment from this", symbol: "plus") {
                    dismiss()
                    model.router.add(fromCard: card)
                }
            }
            if permissions.canTryOnReturn(card) {
                bigButton("Tried — returning", symbol: Hub.Icon.return) {
                    if model.needsWhoseWasThis(card) {
                        whose = card  // "Whose was this?" first; the card moves on once it's chosen
                    } else {
                        model.triedReturning(card)
                        next()
                    }
                }
            } else if permissions.isAdmin, permissions.needsAssignBeforeTryOn(card) {
                // The server files a try-on under the card's person: assign it first.
                Label("Tried — returning: Assign it first", systemImage: Hub.Icon.return)
                    .font(.footnote).foregroundStyle(Hub.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("tryon-assign-first")
            }
            if permissions.allows(.dismissPurchase(card.id), card: card) {
                bigButton("Not clothing", symbol: "tshirt") {
                    model.perform(.dismissPurchase(card.id, notClothing: true), label: "\(card.name) (not clothing)")
                    next()
                }
            }
            bigButton("Skip", symbol: "arrow.right") { next() }
        }
    }

    private func bigButton(_ title: String, symbol: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(prominent ? AnyPrimitiveButtonStyle(.borderedProminent) : AnyPrimitiveButtonStyle(.bordered))
    }

    private func next() { withAnimation { index += 1 } }
}

/// Type-erased button style so one helper can pick prominent or not.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

/// 0.3.9 "Whose was this?": a try-on from an unassigned card assigns the card
/// first. Preselects `data.me`; an admin who isn't a household person must choose.
struct WhoseWasThisPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let card: PurchaseCard
    var done: () -> Void = {}
    @State private var chosen: String?

    var body: some View {
        List {
            Section {
                ForEach(model.whoseWasThisChoices) { person in
                    Button { chosen = person.entityID } label: {
                        HStack(spacing: 12) {
                            InitialsTile(name: person.name, color: [42, 122, 120]).frame(width: 36, height: 36).clipShape(Circle())
                            Text(person.entityID == model.store.meta.me ? "\(person.name) (you)" : person.name)
                                .foregroundStyle(Hub.ink)
                            Spacer()
                            if chosen == person.entityID { Image(systemName: "checkmark").foregroundStyle(Hub.accent) }
                        }
                    }
                    .accessibilityAddTraits(chosen == person.entityID ? .isSelected : [])
                    .accessibilityIdentifier("whose-\(person.entityID)")
                }
            } footer: {
                Text("\(card.name) is assigned to them and goes to their Tried & returned.")
            }
        }
        .navigationTitle("Whose was this?")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if chosen == nil { chosen = model.store.meta.me } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Tried — returning") {
                    model.triedReturning(card, owner: chosen)
                    dismiss()
                    done()
                }
                .disabled(chosen == nil)
                .accessibilityIdentifier("whose-confirm")
            }
        }
        .accessibilityIdentifier("whose-was-this")
    }
}

extension View {
    func whoseWasThis(_ card: Binding<PurchaseCard?>, done: @escaping () -> Void = {}) -> some View {
        sheet(item: card) { card in
            NavigationStack { WhoseWasThisPicker(card: card, done: done) }
                .presentationDetents([.medium, .large])
                .scanButton()
        }
    }
}

/// Household member picker (avatars), for assigning purchase cards.
struct OwnerPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let current: String?
    var choose: (String?) -> Void

    var body: some View {
        List {
            Button { choose(nil); dismiss() } label: {
                Label("Unassigned", systemImage: current == nil ? "checkmark" : "person.crop.circle.dashed")
            }
            ForEach(model.store.meta.persons) { person in
                Button { choose(person.entityID); dismiss() } label: {
                    HStack(spacing: 12) {
                        InitialsTile(name: person.name, color: [42, 122, 120]).frame(width: 36, height: 36).clipShape(Circle())
                        Text(person.name).foregroundStyle(Hub.ink)
                        Spacer()
                        if current == person.entityID { Image(systemName: "checkmark").foregroundStyle(Hub.accent) }
                    }
                }
                .accessibilityAddTraits(current == person.entityID ? .isSelected : [])
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

/// "Quantities need Laundry Hub 0.2.6" where a feature would be.
struct NeedsVersionNote: View {
    let feature: String
    let capability: String

    var body: some View {
        Label("\(feature) need\(feature.hasSuffix("s") || feature.contains(" and ") ? "" : "s") Laundry Hub \(Compatibility.versionAdding(capability)).",
              systemImage: "info.circle")
            .font(.footnote).foregroundStyle(Hub.muted)
    }
}

/// Searchable garment picker for "Match to garment". With purchase groups, each
/// pick matches one unit; the card stays until every unit has a garment.
struct MatchPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let card: PurchaseCard
    var matched: (() -> Void)?
    @State private var search = ""

    var body: some View {
        let words = search.lowercased().split(separator: " ")
        let live = model.store.purchaseCard(card.id) ?? card
        let garments = model.store.activeGarments.filter { g in
            guard !live.garmentIDs.contains(g.id) else { return false }
            let text = "\(g.name) \(g.brand ?? "") \(model.store.personName(g.owner))".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        List {
            if model.permissions.canNewGarmentFromCard(live) {
                Button {
                    dismiss()
                    Task { await model.newGarment(from: live) }
                    matched?()
                } label: {
                    Label("New garment from this", systemImage: "plus.circle")
                }
            } else if model.permissions.canUseAddFlow {
                Button {
                    dismiss()
                    model.router.reviewingPurchases = false
                    model.router.add(fromCard: live)
                } label: {
                    Label("New garment from this", systemImage: "plus.circle")
                }
            }
            ForEach(garments.prefix(60)) { garment in
                Button {
                    // Groups: one unit per garment; a single unit (or older servers) takes all.
                    let units = model.permissions.hasPurchaseGroups && live.unmatchedUnits > 1 ? 1 : nil
                    model.perform(.matchPurchase(card: live.id, garment: garment.id, units: units), label: "matching \(live.name)")
                    dismiss()
                    matched?()
                } label: {
                    HStack(spacing: 12) {
                        GarmentPhoto(garment: garment).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                        Text(garment.name)
                        Spacer()
                        Text(model.store.personName(garment.owner)).font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                .tint(Hub.ink)
            }
        }
        .searchable(text: $search, prompt: "Search garments")
        .navigationTitle(live.unmatchedUnits > 1 ? "Match one of \(live.unmatchedUnits)" : "Match “\(live.name)”")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}
