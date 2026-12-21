import SwiftUI

/// 1.7 (Laundry Hub 0.3.16 `purchase_prefill`): review one purchase card, the
/// panel's per-card review (closet.js purchaseReview, screenshots 39–42).
///
/// Whose is it? (admins) → Details → Care → Tag it now / Wardrobe only. Values come
/// prefilled from the server, tagged "from email" or "suggested" exactly as its
/// `source` says; editing a field drops its tag. Nothing finishes on its own. ×N
/// cards and multi-item orders go one unit at a time with Next / Done. Done returns
/// to Purchases, which stays where it was scrolled underneath this cover.
struct PurchaseCardReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var state: PurchaseReviewState
    @State private var busy = false
    @State private var matching: PurchaseCard?
    @State private var rereading = false
    /// The review as it stood when this card was opened: Done asks first once it differs.
    @State private var initial: PurchaseReviewState?
    @State private var confirmLeave = false
    /// Why the last Add failed, shown in the review (the app's banners sit behind this cover).
    @State private var saveError: String?
    /// Keeps the keyboard on the field being typed in while its tag disappears.
    @FocusState private var focused: String?
    /// The card as it was when opened, in case the store drops it mid-review.
    private let opened: PurchaseCard

    init(card: PurchaseCard, isMember: Bool, me: String?) {
        opened = card
        _state = State(initialValue: PurchaseReviewState(card: card, isMember: isMember, me: me))
    }

    private var card: PurchaseCard { model.store.purchaseCard(state.cardID) ?? opened }
    private var reviewCards: [PurchaseCard] { model.store.purchasesToReview(for: model.permissions) }
    /// 0.3.18: the pickers' choices; nil on older servers (plain text boxes).
    private var vocab: ReviewVocabulary? {
        model.permissions.hasStructuredReview ? model.store.meta.reviewVocabulary : nil
    }
    private var structured: Bool { vocab != nil && state.structured != nil }
    /// On the last step, or anything changed since the card was opened (the step itself aside).
    private var hasUnsavedReview: Bool {
        guard [.owner, .details, .care, .finish].contains(state.step), !busy else { return false }
        if state.step == .finish { return true }
        guard let initial else { return false }
        var now = state
        now.step = initial.step
        return now != initial
    }
    private static let top = "review-top"

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: Hub.Space.s4) {
                        header.id(Self.top)
                        ReviewCardSummary(card: card)
                        if state.steps.contains(state.step) { StepDots(steps: state.steps, current: state.step) }
                        stepBody
                        if state.step == state.steps.first { otherActions }
                    }
                    .padding(Hub.Space.s4)
                    .animation(.default, value: state.step)
                }
                // Each step (and the next card) opens at its top, not where the last one was left.
                .onChange(of: state.step) { scroller.scrollTo(Self.top, anchor: .top) }
                .onChange(of: state.cardID) { scroller.scrollTo(Self.top, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }.accessibilityIdentifier("review-keyboard-done")
                }
            }
            .background(Hub.surface)
            .navigationTitle("Review purchase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if hasUnsavedReview { confirmLeave = true } else { dismiss() }
                    }
                        .accessibilityIdentifier("card-review-done")
                }
            }
            // 1.11 (15): Done used to close the review and drop every choice without a word.
            .confirmationDialog("Add \(state.value("name").isEmpty ? "this garment" : state.value("name")) to the closet?",
                                isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Add to closet") { Task { await finish(tag: false) } }
                    .accessibilityIdentifier("review-leave-add")
                Button("Close without adding", role: .destructive) { dismiss() }
                    .accessibilityIdentifier("review-leave-discard")
                Button("Keep reviewing", role: .cancel) {}
            } message: {
                Text("Your choices are saved only when the garment is added. Add to closet adds it without a tag.")
            }
            .sheet(item: $matching) { card in
                NavigationStack { MatchPicker(card: card) { dismiss() } }.scanButton()
            }
        }
        .accessibilityIdentifier("card-review")
        .onAppear {
            // A card with pickers but no vocabulary to show them: the text boxes.
            if vocab == nil { state.structured = nil }
            if initial == nil { initial = state }
        }
    }

    // MARK: Header

    private var header: some View {
        let left = card.unmatchedUnits
        let text = state.step == .tag || state.step == .added
            ? "\(state.added) added"
            : "Review\(left > 1 ? " · \(left) left on this card" : "")"
        return Text(text)
            .font(.subheadline).foregroundStyle(Hub.muted)
            .accessibilityIdentifier("card-review-header")
    }

    // MARK: Steps

    @ViewBuilder private var stepBody: some View {
        switch state.step {
        case .owner: ownerStep
        case .details: detailsStep
        case .care: careStep
        case .finish: finishStep
        case .tag, .added: afterStep
        }
    }

    private var ownerStep: some View {
        let people: [(id: String?, name: String)] = model.store.meta.persons.map { ($0.entityID, $0.name) } + [(nil, "No owner")]
        return VStack(alignment: .leading, spacing: Hub.Space.s3) {
            HubCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Whose is it?").font(.headline).foregroundStyle(Hub.ink)
                        .accessibilityAddTraits(.isHeader)
                    FlowLayout {
                        ForEach(people, id: \.name) { person in
                            Chip(label: person.name, isOn: state.owner == person.id, clears: false) { state.owner = person.id }
                                .accessibilityLabel(person.name)
                                .accessibilityAddTraits(state.owner == person.id ? .isSelected : [])
                                .accessibilityIdentifier("review-owner-\(person.id ?? "none")")
                        }
                    }
                }
            }
            primary("Next", id: "review-next") { Task { await leaveOwnerStep() } }
                .disabled(busy)
        }
    }

    private var detailsStep: some View {
        VStack(alignment: .leading, spacing: Hub.Space.s3) {
            HubCard {
                VStack(alignment: .leading, spacing: 14) {
                    field("name", "Name", max: 100)
                    field("brand", "Brand", max: 60)
                    if let vocab, structured {
                        brandSuggestions
                        StructuredDetails(state: $state, vocab: vocab, options: card.reviewStructured?.options ?? ReviewOptions(),
                                          showReread: showReread, rereading: rereading,
                                          onReread: { Task { await reread() } },
                                          onToast: { model.showToast($0) })
                    } else {
                        field("size", "Size", max: 20, placeholder: "e.g. M Tall, 32x30, 8.5 W")
                        field("color", "Color", max: 40)
                        field("material", "Material", max: 80, placeholder: "e.g. 100% cotton")
                        field("care", "Care", max: 200, placeholder: "e.g. machine wash cold")
                    }
                }
            }
            if !state.blendIsValid {
                Text("Blend percentages need to add up to 100%, or turn Add blend percentages off.")
                    .font(.footnote).foregroundStyle(Hub.problem)
                    .accessibilityIdentifier("review-blend-problem")
            }
            primary("Next", id: "review-next") { focused = nil; state.step = .care }
                .disabled(!state.blendIsValid)
            if state.steps.first != .details { secondary("Back", id: "review-back") { state.step = .owner } }
        }
    }

    /// 0.3.18 `review_suggestions`: the store's own brand and the owner's brands, tap to use.
    @ViewBuilder private var brandSuggestions: some View {
        let brands = (card.reviewStructured?.options.brand ?? []).filter { !$0.isEmpty && $0 != state.value("brand") }
        if model.permissions.hasReviewSuggestions, !brands.isEmpty {
            FlowLayout {
                ForEach(brands, id: \.self) { brand in
                    Chip(label: brand, clears: false) { state.set("brand", brand) }
                        .accessibilityLabel("Use brand \(brand)")
                        .accessibilityIdentifier("review-brand-\(brand)")
                }
            }
            .accessibilityIdentifier("review-brand-suggestions")
        }
    }

    /// "Read the email again": admins, emails connected, and the card has no color or size.
    private var showReread: Bool {
        model.permissions.canRereadPurchases && model.store.meta.purchases?.connected == true
            && (card.color ?? "").isEmpty && (card.size ?? "").isEmpty
    }

    private var careStep: some View {
        VStack(alignment: .leading, spacing: Hub.Space.s3) {
            if let vocab, structured, model.permissions.hasCareSymbols {
                HubCard { CareSymbolPicker(state: $state, vocab: vocab) }
            }
            HubCard {
                VStack(alignment: .leading, spacing: 12) {
                    zoneChoice("wash_bin", "Wash bin", zones: model.store.washBins)
                    zoneChoice("dry_type", "Dry type", zones: model.store.dryTypes)
                    Toggle("Decide care later", isOn: $state.decideCareLater)
                        .tint(Hub.accent)
                        .accessibilityIdentifier("review-care-later")
                }
            }
            primary("Next", id: "review-next") { state.step = .finish }
            secondary("Back", id: "review-back") { state.step = .details }
        }
    }

    private var finishStep: some View {
        let picked = vocab.map { $0.sizeLabel(state.structured?.size) } ?? ""
        let text = structured ? picked : state.value("size")
        let size = text.isEmpty ? "not set" : text
        let care = state.decideCareLater ? "care later" : [
            state.value("wash_bin").isEmpty ? "suggested bin" : model.store.zoneName(state.value("wash_bin")),
            state.value("dry_type").isEmpty ? "suggested drying" : model.store.zoneName(state.value("dry_type")),
        ].joined(separator: " · ")
        let owner = state.isMember ? model.store.personName(state.owner) : (state.owner.map(model.store.personName) ?? "No owner")
        return VStack(alignment: .leading, spacing: Hub.Space.s3) {
            HubCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add it to the closet").font(.headline).foregroundStyle(Hub.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text([state.value("name"), owner, "size \(size)", care].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Hub.muted)
                        .accessibilityIdentifier("review-summary")
                }
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(Hub.problem)
                    .accessibilityIdentifier("review-save-error")
            }
            primary(busy ? "Adding…" : "Tag it now", id: "review-tag-now") { Task { await finish(tag: true) } }
                .disabled(busy)
                .accessibilityHint("Adds the garment, then waits for a new tag at a station or your phone")
            secondary("Wardrobe only", id: "review-wardrobe-only") { Task { await finish(tag: false) } }
                .disabled(busy)
                .accessibilityHint("Adds the garment without a tag")
            secondary("Back", id: "review-back") { state.step = .care }
        }
    }

    /// After Tag it now (waiting for the tag) or Wardrobe only with more in this order.
    @ViewBuilder private var afterStep: some View {
        let next = state.nextInOrder(in: reviewCards)
        VStack(alignment: .leading, spacing: Hub.Space.s3) {
            if state.step == .tag, let id = state.garmentID {
                tagWaiting(id)
            } else {
                HubCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(state.garmentName ?? "Garment") added to the closet").font(.headline).foregroundStyle(Hub.ink)
                        Text("No tag yet: attach one any time from the garment.").font(.subheadline).foregroundStyle(Hub.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
                .accessibilityIdentifier("review-added")
            }
            if let next {
                primary(next.id == state.cardID ? "Next one on this card" : "Next item in this order", id: "review-next-in-order") {
                    state = state.next(next, me: model.store.meta.me)
                    initial = state  // a fresh item: Done closes at once until something changes
                }
            }
            secondary("Done", id: "review-finished") { dismiss() }
        }
    }

    private func tagWaiting(_ garmentID: String) -> some View {
        let tagged = model.store.garment(garmentID)?.isTagged == true
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 6) {
                if tagged {
                    Label("Tag linked", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Hub.ok)
                    Text("\(state.garmentName ?? "The garment") is in the closet with its tag.")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                } else if let session = model.attachSession(for: garmentID) {
                    let left = max(0, Int(session.until.timeIntervalSince(context.date)))
                    Label("Tap the tag now", systemImage: "dot.radiowaves.left.and.right").font(.headline).foregroundStyle(Hub.accent)
                    Text("Hold the new tag to a station, or press Scan and hold it near the top of your iPhone. \(left / 60):\(String(format: "%02d", left % 60)) left.")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                } else {
                    Label("Tag not linked", systemImage: "tag").font(.headline).foregroundStyle(Hub.ink)
                    Text("\(state.garmentName ?? "The garment") is in the closet. If the tag wasn't tapped in time, attach it later from the garment.")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.accentTint, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review-tag-waiting")
        }
    }

    @ViewBuilder private var otherActions: some View {
        let permissions = model.permissions
        FlowLayout {
            if permissions.allows(.matchPurchase(card: card.id, garment: ""), card: card) {
                Button("It's a garment I have") { matching = card }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("review-have-it")
            }
            if permissions.allows(.dismissPurchase(card.id), card: card) {
                Button("Not clothing") {
                    model.perform(.dismissPurchase(card.id, notClothing: true), label: "\(card.name) (not clothing)")
                    model.showToast("Marked not clothing")
                    dismiss()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("review-not-clothing")
            }
        }
    }

    // MARK: Controls

    private func field(_ key: String, _ label: String, max: Int, placeholder: String = "") -> some View {
        let tag = state.tag(key)
        let value = state.value(key)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Hub.ink)
                if let tag { SourceTag(text: tag, source: state.sources[key]) }
            }
            .accessibilityHidden(true)  // read with the field below
            TextField(placeholder.isEmpty ? label : placeholder, text: Binding(
                get: { state.value(key) },
                set: { state.set(key, String($0.prefix(max))) }
            ))
            // The panel's inputs: card-coloured with a border, in light and dark (.roundedBorder is black in dark).
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(minHeight: Hub.touch)
            .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(Hub.borderStrong))
            .focused($focused, equals: key)
            .submitLabel(.done)
            .onSubmit { focused = nil }
            .autocorrectionDisabled()
            .textInputAutocapitalization(key == "size" ? .characters : .sentences)
            .accessibilityLabel(label)
            .accessibilityValue([value.isEmpty ? "empty" : value, tag].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("review-field-\(key)")
        }
    }

    private func zoneChoice(_ key: String, _ label: String, zones: [Zone]) -> some View {
        let tag = state.tag(key)
        let current = state.value(key)
        let options: [(id: String, name: String, color: [Int]?)] = [("", "Suggest for me", nil)] + zones.map { ($0.id, $0.name, $0.color) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(label).font(.subheadline).foregroundStyle(Hub.muted)
                if let tag { SourceTag(text: tag, source: state.sources[key]) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel([label, tag].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.isHeader)
            FlowLayout {
                ForEach(options, id: \.id) { option in
                    let on = current == option.id
                    Chip(label: option.name, dot: option.color, isOn: on, clears: false) { state.set(key, option.id) }
                        .accessibilityLabel("\(label), \(option.name)")
                        .accessibilityValue(on && tag != nil ? tag! : "")
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("review-\(key)-\(option.id.isEmpty ? "suggest" : option.id)")
                }
            }
        }
    }

    private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 50) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(id)
    }

    private func secondary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 50) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(id)
    }

    // MARK: Actions

    /// Leaving "Whose is it?": the wash bin / dry type suggestion for that person.
    private func leaveOwnerStep() async {
        busy = true
        if let result = await model.call(.reviewValues(state.cardID, owner: .set(state.owner))),
           let values = try? result.decode(ReviewValues.self) {
            state.apply(values)
        }
        busy = false
        state.step = .details
    }

    /// 0.3.18: read this card's emails again, then start over from what came through
    /// (keeping the step, owner and the count).
    private func reread() async {
        rereading = true
        defer { rereading = false }
        guard let result = await model.call(.purchaseReread([state.cardID]), timeout: .seconds(120)) else { return }
        await model.engine?.refresh()
        let updated = result["updated_cards"]?.intValue ?? 0
        if updated > 0, let fresh = model.store.purchaseCard(state.cardID) {
            var next = state.next(fresh, me: model.store.meta.me)
            next.step = state.step
            state = next
            model.showToast("Filled in from the email")
        } else {
            model.showToast(result["error"]?.stringValue ?? "Nothing new in the email")
        }
    }

    /// One garment for one unit; then wait for the tag, offer the next item, or go back.
    private func finish(tag: Bool) async {
        busy = true
        defer { busy = false }
        saveError = nil
        let shown = Set(model.store.banners.map(\.id))
        guard let result = await model.call(state.command, timeout: .seconds(90)) else {
            // The error went to a banner behind this cover: bring it here, on the last step.
            let banner = model.store.banners.last { !shown.contains($0.id) }
            if let banner { model.store.dismissBanner(banner.id) }
            saveError = "Not added: \(banner?.message ?? "Home Assistant didn't answer.") Try again."
            state.step = .finish
            return
        }
        guard let garment = try? result.decode(Garment.self) else {
            // Saved on Home Assistant; only its answer couldn't be read here.
            await model.engine?.refresh()
            model.showToast("Added to the closet")
            dismiss()
            return
        }
        state.added += 1
        state.garmentID = garment.id
        state.garmentName = garment.name
        if tag { _ = await model.startAttach(garment, replace: false) }
        await model.engine?.refresh()  // the card's `remaining` and the order's other cards
        let next = state.nextInOrder(in: reviewCards)
        if !tag, next == nil {
            model.showToast("\(garment.name) added to the closet")
            dismiss()
            return
        }
        state.step = tag ? .tag : .added
    }
}

/// The card at the top of the review: photo, name ×N, store · date · price, brand · colour · size.
struct ReviewCardSummary: View {
    let card: PurchaseCard

    var body: some View {
        HubCard {
            HStack(alignment: .top, spacing: 12) {
                CardPhoto(card: card)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: Hub.radiusControl))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(card.name).font(.headline).foregroundStyle(Hub.ink)
                        if card.units > 1 {
                            Text("×\(card.units)").font(.subheadline.weight(.semibold)).foregroundStyle(Hub.accent)
                        }
                    }
                    Text([card.store, card.orderDate.map(Format.day), Format.money(card.unitPrice, card.currency)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Hub.muted)
                    let details = [card.brand, card.color, card.size, card.sizeCut?.capitalized].compactMap { $0?.isEmpty == false ? $0 : nil }
                    if !details.isEmpty {
                        Text(details.joined(separator: " · ")).font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("card-review-summary")
    }
}

/// "from email" / "suggested": a small tag beside a prefilled field.
struct SourceTag: View {
    let text: String
    let source: String?

    var body: some View {
        let suggested = source == "suggested"
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(suggested ? Hub.warn : Hub.accent)
            .background(suggested ? Hub.warnTint : Hub.accentTint, in: Capsule())
            .accessibilityLabel(text)
    }
}

/// The review's step dots ("Step 2 of 4").
struct StepDots: View {
    let steps: [PurchaseReviewState.Step]
    let current: PurchaseReviewState.Step

    var body: some View {
        let index = steps.firstIndex(of: current) ?? 0
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { offset, _ in
                Capsule()
                    .fill(offset == index ? Hub.accent : Hub.borderStrong)
                    .frame(width: offset == index ? 20 : 8, height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of \(steps.count)")
        .accessibilityIdentifier("review-steps")
    }
}
