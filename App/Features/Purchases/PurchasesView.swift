import SwiftUI

/// The purchase inbox (closet.js purchasesInbox). Nothing is matched automatically.
struct PurchasesView: View {
    @Environment(AppModel.self) private var model
    @State private var archived = false
    @State private var matching: PurchaseCard?
    @State private var checking = false

    var body: some View {
        let store = model.store
        let status = store.meta.purchases
        let cards = archived ? store.archivedCards : store.waitingCards
        List {
            Section {
                Picker("View", selection: $archived) {
                    Text("Waiting · \(store.waitingCards.count)").tag(false)
                    Text("Archived · \(store.archivedCards.count)").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                HStack {
                    if status?.connected == true {
                        Text("Checked \(Format.ago(status?.lastCheck))\(status?.lastError.map { " · last problem: \($0)" } ?? "")")
                    } else {
                        Text("Purchase emails aren't connected. Connect them in Laundry Hub → Configure → Purchase emails.")
                    }
                    Spacer()
                    if status?.connected == true, !archived {
                        Button(checking ? "Checking…" : "Check now") {
                            Task {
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
                        .disabled(checking)
                    }
                }
                .font(.footnote).foregroundStyle(Hub.muted)
            }
            if !archived, let offers = status?.uniformOffers, !offers.isEmpty {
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
            Section {
                if cards.isEmpty {
                    ContentUnavailableView(archived ? "Nothing archived" : "No purchases waiting", systemImage: "bag",
                                           description: Text(archived ? "Dismissed cards and cards archived after a while show up here."
                                                             : "New orders from the stores you chose show up here."))
                }
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 10) {
                        PurchaseCardRow(card: card)
                        if archived {
                            HStack {
                                Text("\(card.status == "not_clothing" ? "Not clothing" : card.status == "dismissed" ? "Dismissed" : "Archived") \(Format.ago(card.statusChanged))")
                                    .font(.footnote).foregroundStyle(Hub.muted)
                                Spacer()
                                Button("Restore") { model.perform(.restorePurchase(card.id), label: "restoring \(card.name)") }
                                    .buttonStyle(.borderedProminent)
                            }
                        } else {
                            HStack {
                                Button("Match to garment") { matching = card }.buttonStyle(.borderedProminent)
                                Button("Dismiss") { model.perform(.dismissPurchase(card.id), label: "dismissing \(card.name)") }
                                    .buttonStyle(.bordered)
                                Button("Not clothing") { model.perform(.dismissPurchase(card.id, notClothing: true), label: "\(card.name) (not clothing)") }
                                    .buttonStyle(.bordered)
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("From the order emails of the stores you chose. Nothing is matched automatically.")
            }
        }
        .navigationTitle("Purchases")
        .sheet(item: $matching) { card in
            NavigationStack { MatchPicker(card: card) }
        }
        .refreshable { await model.engine?.refresh(full: true) }
    }
}

struct PurchaseCardRow: View {
    let card: PurchaseCard

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CardPhoto(card: card).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(card.name).font(.headline)
                Text([card.brand, card.color, card.size].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Hub.muted)
                Text([card.store, card.orderDate, Format.money(card.unitPrice, card.currency),
                      (card.quantity ?? 1) > 1 ? "×\(card.quantity ?? 1)" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Searchable garment picker for "Match to garment".
struct MatchPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let card: PurchaseCard
    @State private var search = ""

    var body: some View {
        let words = search.lowercased().split(separator: " ")
        let garments = model.store.activeGarments.filter { g in
            let text = "\(g.name) \(g.brand ?? "") \(model.store.personName(g.owner))".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        List(garments.prefix(60)) { garment in
            Button {
                model.perform(.matchPurchase(card: card.id, garment: garment.id), label: "matching \(card.name)")
                dismiss()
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
        .searchable(text: $search, prompt: "Search garments")
        .navigationTitle("Match “\(card.name)”")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}
