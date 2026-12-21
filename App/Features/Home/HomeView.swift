import SwiftUI

/// Home (home.js): tiles per closet and wash bin, drying, missing. Tiles drill into Closet.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var garments: [Garment] { model.store.activeGarments }

    var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 160), spacing: 12)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s5) {
                if !model.store.hasData {
                    loading
                } else if garments.isEmpty {
                    empty
                } else {
                    content
                }
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Laundry Hub")
        .refreshable { await model.engine?.refresh() }
    }

    private var loading: some View {
        HubCard {
            HStack(spacing: 12) {
                ProgressView()
                Text("Loading from Home Assistant…").foregroundStyle(Hub.muted)
            }
        }
    }

    private var empty: some View {
        HubCard(padding: Hub.Space.s5) {
            VStack(spacing: 12) {
                Image(systemName: "tag").font(.largeTitle).foregroundStyle(Hub.accent)
                Text("No garments yet").font(.title3.bold())
                Text(model.permissions.isAdmin ? "Tap a new tag on any station, or scan one with your iPhone."
                     : "Garments assigned to you in Laundry Hub show up here.")
                    .multilineTextAlignment(.center).foregroundStyle(Hub.muted)
                if model.permissions.canCreateGarments {
                    Button("Add a garment") { model.router.add(uid: nil) }.buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var content: some View {
        let inWash = garments.filter { $0.garmentState == .inWash }
        Text("\(garments.count) garment\(garments.count == 1 ? "" : "s") · \(inWash.count) in the wash")
            .font(.subheadline).foregroundStyle(Hub.muted)
            .accessibilityIdentifier("home-summary")
        // v0.3.15: the progress flow, above every other card (hidden without `flow` or a person).
        if let flow = model.store.flowCounts { FlowStrip(counts: flow) }

        // home.js order: Purchases, Missing, Today, the oldest fit question, retire, Still want this?
        PurchasesCard(cards: model.store.purchasesToReview(for: model.permissions))
        MissingCard(missing: garments.filter(\.missing), days: model.store.meta.missingAfterDays)
        // v0.3.8: the load in progress, or "Wash a bin".
        WashCard()
        TodayCard()
        let asking = garments.filter { $0.v3.fitQuestion != nil }
            .sorted { ($0.v3.fitQuestion?.askedAt ?? "") < ($1.v3.fitQuestion?.askedAt ?? "") }
        if let first = asking.first { FitCard(garment: first) }
        if let retire = garments.first(where: { $0.v3.retireSuggested }) { RetireCard(garment: retire) }
        ForEach(garments.filter { $0.v3.stillWant != nil }.prefix(2)) { StillWantCard(garment: $0) }

        SectionLabel("Closets")
        LazyVGrid(columns: columns, spacing: 12) {
            // v0.3.19: the server's closets (added and renamed ones too).
            ForEach(model.store.closets) { closet in
                let items = garments.filter { $0.garmentState == .putAway && $0.location == closet.id }
                Tile(name: closet.name, items: items, hint: "Empty") {
                    model.router.drill(.closet(closet.id))
                }
            }
            // v0.3.0: out of the closet (wearing, or on the pile); shown while anything is out.
            let out = garments.filter(\.isOut)
            if model.permissions.showsOutPile, !out.isEmpty {
                Tile(name: "Out", items: out, hint: "Nothing out") { model.router.drill(.location(.wearing)) }
            }
        }

        SectionLabel("Drying")
        let drying = garments.filter { $0.garmentState == .drying }
        let oldest = drying.compactMap(\.dryingSince).min()
        LazyVGrid(columns: columns, spacing: 12) {
            Tile(name: "Drying", items: drying, hint: "Nothing drying",
                 footnote: oldest.map { "Oldest: \(Format.ago($0))" }) {
                model.router.drill(.location(.drying))
            }
            // v0.3.8: machine-dried by a load, waiting to be put away. The count is
            // the server's sensor on 0.3.9, counted here on older servers.
            if model.permissions.hasLoads || model.permissions.hasCleanSensor {
                Tile(name: LocationKey.toPutAway.label, items: model.store.cleanToPutAway,
                     count: model.store.cleanToPutAwayCount, hint: "Nothing to put away") {
                    model.router.drill(.location(.toPutAway))
                }
            }
        }

        SectionLabel("In the wash")
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(model.store.washBins) { bin in
                Tile(name: bin.name, items: inWash.filter { $0.washBin == bin.id }, strip: bin.color, hint: "Empty") {
                    model.router.drill(.bin(bin.id))
                }
            }
        }
    }
}

/// "Purchases · N to review" with three thumbnails, at the top of Home.
struct PurchasesCard: View {
    @Environment(AppModel.self) private var model
    let cards: [PurchaseCard]

    var body: some View {
        if !cards.isEmpty {
            Button { model.router.openPurchases() } label: {
                HStack(spacing: 12) {
                    HStack(spacing: -10) {
                        ForEach(cards.prefix(3)) { card in
                            CardPhoto(card: card)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Hub.card, lineWidth: 2))
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Purchases · \(cards.count) to review").font(.headline).foregroundStyle(Hub.ink)
                        Text(cards.prefix(2).map(\.name).joined(separator: ", ") + (cards.count > 2 ? "…" : ""))
                            .font(.subheadline).foregroundStyle(Hub.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Hub.muted)
                }
                .padding(Hub.Space.s4)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusCard))
                .overlay(RoundedRectangle(cornerRadius: Hub.radiusCard).strokeBorder(Hub.accent.opacity(0.45)))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Purchases, \(cards.count) to review")
            .accessibilityHint("Opens the purchase inbox")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("purchases-card")
        }
    }
}

struct MissingCard: View {
    @Environment(AppModel.self) private var model
    let missing: [Garment]
    let days: Int

    var body: some View {
        if !missing.isEmpty {
            Button { model.router.drill(.location(.missing)) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3).foregroundStyle(Hub.warn)
                        .frame(width: 40, height: 40)
                        .background(Hub.warnTint, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Missing (not seen in \(days) days) · \(missing.count)").font(.headline)
                        Text("\(missing.prefix(3).map(\.name).joined(separator: ", "))\(missing.count > 3 ? "…" : "")")
                            .font(.subheadline).foregroundStyle(Hub.muted).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Hub.muted)
                }
                .padding(Hub.Space.s4)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusCard))
                .overlay(RoundedRectangle(cornerRadius: Hub.radiusCard).strokeBorder(Hub.warn.opacity(0.4)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("missing-card")
            .accessibilityHint("Shows missing garments")
        }
    }
}

/// A Home tile: name, count, up to three cover thumbnails (+N).
struct Tile: View {
    let name: String
    let items: [Garment]
    /// The number shown, when the server counts more than this device sees.
    var count: Int?
    var strip: [Int]?
    var hint: String
    var footnote: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    if let strip { ZoneDot(strip, size: 12) }
                    Text(name).font(.headline).foregroundStyle(Hub.ink).lineLimit(2)
                    Spacer(minLength: 4)
                    Text("\(count ?? items.count)").font(.title2.weight(.bold)).foregroundStyle(Hub.accent).monospacedDigit()
                }
                if items.isEmpty {
                    Text(hint).font(.subheadline).foregroundStyle(Hub.muted)
                        .frame(height: 44, alignment: .leading)
                } else {
                    HStack(spacing: 6) {
                        // Two covers + "+N" fit a phone grid column.
                        ForEach(items.prefix(2)) { garment in
                            GarmentPhoto(garment: garment)
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        if items.count > 2 {
                            Text("+\(items.count - 2)").font(.footnote.weight(.semibold))
                                .minimumScaleFactor(0.6)
                                .frame(width: 40, height: 40)
                                .background(Hub.accentTint, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(Hub.accent)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if let footnote { Text(footnote).font(.footnote).foregroundStyle(Hub.muted) }
            }
            .padding(Hub.Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.card)
            .overlay(alignment: .top) {
                if let strip { Color(rgb: strip).frame(height: 5) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Hub.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: Hub.radiusCard).strokeBorder(Hub.border))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(items.count) garment\(items.count == 1 ? "" : "s")\(footnote.map { ", \($0)" } ?? "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tile-\(name)")
    }
}
