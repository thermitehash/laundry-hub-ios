import SafariServices
import SwiftUI

/// Status on the garment page (detail.js `lifecycleSection`): Active · Stored ·
/// For sale · Sold · Donated · Returned, "Returned it", "Tried before…" and the
/// sale listing with Copy / Rewrite. The price is an estimate.
struct LifecycleSection: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var rewriting = false

    var body: some View {
        let p = model.permissions
        if model.store.wardrobeEnabled, (!garment.isActive && !garment.isDraft) || garment.v3.listing != nil || garment.v3.triedBefore != nil
            || (garment.lifecycle == Lifecycle.forSale.rawValue && p.canChangeLifecycle(garment)) {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    // 1.18: the status itself is set from the ⋯ menu (StatusMenu); this card shows
                    // what goes with one that isn't Active, and the sale listing.
                    SectionLabel(Lifecycle(rawValue: garment.lifecycle)?.label ?? "Status")
                    if Lifecycle(rawValue: garment.lifecycle)?.freesTags == true {
                        Text("Its tag was freed for another garment.").font(.footnote).foregroundStyle(Hub.muted)
                    } else if !garment.isActive {
                        Text("Change it from the ⋯ menu.").font(.footnote).foregroundStyle(Hub.muted)
                    }
                    if let tried = garment.v3.triedBefore {
                        TriedBeforeBadge(tried: tried)
                    }
                    if let listing = garment.v3.listing {
                        listingView(listing)
                    } else if garment.lifecycle == Lifecycle.forSale.rawValue, p.canChangeLifecycle(garment) {
                        Button(rewriting ? "Writing…" : "Write a listing") { rewrite() }
                            .buttonStyle(.small).disabled(rewriting)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lifecycle-section")
        } else if model.store.wardrobeEnabled, !p.hasDonateSell, p.isAdmin {
            NeedsLaundryHubNote(feature: "Status, selling and donating", capability: Capability.donateSell)
        }
    }

    private func listingView(_ listing: Listing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(listing.title).font(.headline).textSelection(.enabled)
            Text(listing.text).font(.body).textSelection(.enabled)
            Text([listing.price.flatMap { Format.money($0, listing.currency ?? model.store.meta.wardrobe.currency) }
                    .map { "Suggested price \($0) (an estimate)" } ?? "No price estimate",
                  listing.method == "ai" ? "written by AI" : "written by Laundry Hub"].joined(separator: " · "))
                .font(.footnote).foregroundStyle(Hub.muted)
                .accessibilityIdentifier("listing-price")
            HStack {
                Button("Copy") { model.copyListing(listing) }.buttonStyle(.small).accessibilityIdentifier("copy-listing")
                if model.permissions.canChangeLifecycle(garment) {
                    Button(rewriting ? "Writing…" : "Rewrite") { rewrite() }.buttonStyle(.small).disabled(rewriting)
                }
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("listing")
    }

    private func rewrite() {
        rewriting = true
        Task {
            await model.rewriteListing(garment)
            rewriting = false
        }
    }
}

/// 1.18 (Heather 2026-12-23): Active, Stored, For sale, Sold, Donated, Returned, in the
/// garment page's ⋯ menu instead of a card (set rarely, "once maybe ever").
struct StatusMenu: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    let onReturned: () -> Void

    var body: some View {
        let p = model.permissions
        Menu {
            ForEach(Lifecycle.allCases) { value in
                let on = garment.lifecycle == value.rawValue
                Button {
                    guard !on else { return }
                    if value == .returned { onReturned() } else { model.setLifecycle(garment, value) }
                } label: {
                    if on { Label(value.label, systemImage: "checkmark") } else { Text(value.label) }
                }
                .disabled(value == .returned ? !p.canReturn(garment) : !p.canChangeLifecycle(garment))
                .accessibilityIdentifier("status-\(value.rawValue)")
            }
        } label: {
            Label("Status: \(Lifecycle(rawValue: garment.lifecycle)?.label ?? garment.lifecycle)", systemImage: "archivebox")
        }
        .accessibilityIdentifier("status-menu")
    }
}

/// "Returned it": pick the reasons (optional), then confirm.
struct ReturnedItSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    @State private var reasons: [String] = []
    @State private var note = ""

    var body: some View {
        Form {
            Section {
                Text("\(garment.name) moves to Tried & returned. Its tag is freed for another garment.")
                    .font(.subheadline).foregroundStyle(Hub.muted)
            }
            Section("Why? (optional)") {
                ReasonChips(reasons: TryOn.reasons, selected: $reasons)
                TextField("Note", text: $note)
            }
        }
        .navigationTitle("Returned it")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Returned it") {
                    model.returned(garment, reasons: reasons, note: note.isEmpty ? nil : note)
                    dismiss()
                }
                .accessibilityIdentifier("confirm-returned")
            }
        }
    }
}

/// "Tried before: size M, returned (too small)".
struct TriedBeforeBadge: View {
    let tried: TriedBefore

    var body: some View {
        Label(tried.text, systemImage: Hub.Icon.return)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(Hub.warn)
            .background(Hub.warnTint, in: Capsule())
            .accessibilityIdentifier("tried-before")
    }
}

/// "Size notes" for a brand: what was tried and how it went.
struct SizeNotesBadge: View {
    let brand: String
    let notes: [SizeNote]

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Label("Size notes · \(brand)", systemImage: Hub.Icon.fit).font(.footnote.weight(.semibold))
                Text(notes.prefix(4).map(\.text).joined(separator: " · ")).font(.footnote)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Hub.ink)
            .background(Hub.accentTint, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("size-notes")
        }
    }
}

/// "From the store page" (detail.js `storePage`): styling notes, the store's
/// styled-with phrases, "You already own…", and related products (Pairs with /
/// Similar) that open in Safari.
struct StorePageSection: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var safari: URL?

    var body: some View {
        let v3 = garment.v3
        if v3.stylingNotes != nil || !v3.relatedItems.isEmpty || !v3.styledOwned.isEmpty {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("From the store page")
                    if let notes = v3.stylingNotes { Text(notes).font(.body).accessibilityIdentifier("styling-notes") }
                    if !v3.styledWith.isEmpty {
                        FlowLayout(spacing: 6) { ForEach(v3.styledWith, id: \.self) { TagPill(text: $0, tint: Hub.muted) } }
                    }
                    ForEach(v3.styledOwned, id: \.id) { owned in
                        Button { model.router.openGarment(owned.id) } label: {
                            (Text("You already own \(owned.descriptor ?? "something like it"): ").foregroundStyle(Hub.muted)
                                + Text(owned.name).foregroundStyle(Hub.accent).underline())
                                .font(.subheadline).multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("already-own-\(owned.id)")
                    }
                    ForEach(v3.relatedItems) { item in
                        RelatedItemRow(item: item) { safari = $0 }
                    }
                }
            }
            .sheet(item: Binding(get: { safari.map(IdentifiedURL.init) }, set: { safari = $0?.url })) { item in
                SafariView(url: item.url).ignoresSafeArea()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("store-page")
        }
    }
}

struct RelatedItemRow: View {
    @Environment(AppModel.self) private var model
    let item: RelatedItem
    var open: (URL) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TagPill(text: item.kindLabel)
            VStack(alignment: .leading, spacing: 2) {
                if let link = item.url, let url = URL(string: link), url.scheme?.hasPrefix("http") == true {
                    Button { open(url) } label: {
                        Text(item.name.isEmpty ? "Product" : item.name).underline().multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Hub.accent)
                } else {
                    Text(item.name)
                }
                if let owned = item.ownedLike {
                    Text("You have: \(owned.name)").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            Spacer(minLength: 0)
            if let price = Format.money(item.price, item.currency ?? model.store.meta.wardrobe.currency) {
                Text(price).font(.subheadline).foregroundStyle(Hub.muted)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item.url != nil ? .isLink : [])
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Safari in a sheet, so the person comes back to the garment.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
