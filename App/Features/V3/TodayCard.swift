import SwiftUI

/// "Today's outfit" on Home (home.js `todayCard`): day type and weather, up to
/// three outfits with Wear this / Skip (one may be the wildcard), then Suggest
/// again · Occasion · Athletic. Thumbnails open the garment.
/// v0.3.28: what the person picked as worn today replaces the suggestions until midnight.
struct TodayCard: View {
    @Environment(AppModel.self) private var model
    @State private var chosenOwner: String?
    @State private var busy: String?
    /// "Show suggestions" over a pick; choosing another person or picking again goes back.
    @State private var showIdeas = false
    @State private var picking: Picking?
    /// Changes at midnight, so yesterday's pick goes away on an open screen.
    @State private var day = Self.today

    private struct Picking: Identifiable {
        let owner: String
        let isMe: Bool
        let start: [String]
        var id: String { owner }
    }

    static let contexts: [(id: String, label: String)] = [("auto", "Today"), ("occasion", "Occasion"), ("athletic", "Athletic")]

    var owners: [String] { model.store.feedOwners }
    var owner: String? { chosenOwner.flatMap { owners.contains($0) ? $0 : nil } ?? owners.first }

    var body: some View {
        if model.permissions.hasSuggestions, let owner {
            let answer = model.store.meta.suggestions[owner]
            let worn = model.store.wearing(owner)
            HubCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Today's outfit").font(.caption.weight(.semibold)).foregroundStyle(Hub.muted)
                        .textCase(.uppercase)
                    if owners.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(owners, id: \.self) { person in
                                    Chip(label: model.store.personName(person), isOn: person == owner, clears: false) {
                                        chosenOwner = person
                                        showIdeas = false
                                    }
                                }
                            }
                        }
                    }
                    if let worn, !showIdeas {
                        wearing(owner, worn)
                    } else {
                        suggestions(owner, answer, worn: worn)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("today-card")
            .id(day)
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                day = Self.today
                showIdeas = false
            }
            .onChange(of: worn == nil) { showIdeas = false }
            .sheet(item: $picking, onDismiss: { showIdeas = false }) { target in
                NavigationStack { WearingSheet(owner: target.owner, isMe: target.isMe, picked: target.start) }
            }
            .task(id: model.router.requestToday) {
                // The morning notification opens Home and asks for today's outfit.
                guard model.router.requestToday else { return }
                model.router.requestToday = false
                if answer?.date != Self.today { await suggest(owner, "auto") }
            }
        }
    }

    @ViewBuilder
    private func suggestions(_ owner: String, _ answer: Suggestion?, worn: WearingToday?) -> some View {
        if let answer {
            Text(headline(answer)).font(.headline).accessibilityIdentifier("today-headline")
            // v0.3.5/0.3.6: the forecast for the hours you're out.
            if let window = answer.windowText {
                VStack(alignment: .leading, spacing: 2) {
                    Text(window).font(.footnote.weight(.semibold))
                    if let details = answer.weather?.details(in: model.store.weatherUnits), !details.isEmpty {
                        Text(details).font(.footnote)
                    }
                }
                .foregroundStyle(Hub.muted)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today-window")
            }
            if answer.outfits.isEmpty {
                Text("Nothing suitable is clean right now.").font(.subheadline).foregroundStyle(Hub.muted)
            }
            ForEach(answer.outfits) { outfit in
                Divider()
                OutfitRow(owner: owner, outfit: outfit)
            }
        } else {
            Text("Nothing suggested yet").font(.headline)
        }
        FlowLayout {
            ForEach(Self.contexts, id: \.id) { context in
                Button {
                    Task { await suggest(owner, context.id) }
                } label: {
                    Text(busy == context.id ? "Thinking…"
                         : context.id == "auto" ? (answer == nil ? "Suggest an outfit" : "Suggest again") : context.label)
                }
                .buttonStyle(SmallButtonStyle(prominent: context.id == "auto"))
                .disabled(busy != nil)
                .accessibilityIdentifier("suggest-\(context.id)")
            }
            if model.permissions.hasWearingToday {
                if worn != nil {
                    Button(isMe(owner) ? "Back to what I'm wearing" : "Back to what \(model.firstName(owner)) is wearing") { showIdeas = false }
                        .buttonStyle(.small).accessibilityIdentifier("wearing-back")
                } else {
                    Button(isMe(owner) ? "Pick what I'm wearing" : "Pick what \(model.firstName(owner)) is wearing") { pick(owner) }
                        .buttonStyle(.small).accessibilityIdentifier("wearing-pick")
                }
            }
        }
    }

    /// What's on: thumbnails and names, Change, Show suggestions.
    private func wearing(_ owner: String, _ worn: WearingToday) -> some View {
        let items = worn.garmentIDs.compactMap { model.store.garment($0) }
        return VStack(alignment: .leading, spacing: 12) {
            Label("Wearing today", systemImage: Hub.Icon.check).font(.headline)
                .accessibilityIdentifier("wearing-today")
            FlowLayout(spacing: 8) { GarmentThumbs(items: items) }
            Text(items.map(\.name).joined(separator: " + ")).font(.body).accessibilityIdentifier("wearing-names")
            FlowLayout {
                Button("Change") { pick(owner) }
                    .buttonStyle(.smallProminent).accessibilityIdentifier("wearing-change")
                Button("Show suggestions") { showIdeas = true }
                    .buttonStyle(.small).accessibilityIdentifier("wearing-ideas")
            }
        }
    }

    /// The signed-in person, or the only one in the household.
    private func isMe(_ owner: String) -> Bool { owners.count < 2 || model.store.apiInfo?.owner == owner }

    /// Starts from today's pick, else the outfit they chose with Wear this.
    private func pick(_ owner: String) {
        let answer = model.store.meta.suggestions[owner]
        let chosen = answer?.date == Self.today ? answer?.outfits.first { $0.response == "wear" }?.garmentIDs : nil
        let start = model.store.wearing(owner)?.garmentIDs ?? chosen ?? []
        // Only what the sheet lists: a hidden selection would be refused by the server.
        let listed = start.filter { id in model.store.garment(id).map { $0.owner == owner && $0.isActive } ?? false }
        picking = Picking(owner: owner, isMe: isMe(owner), start: listed)
    }

    static var today: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }

    private func headline(_ answer: Suggestion) -> String {
        var text = answer.headline(in: model.store.weatherUnits)
        if let anchor = answer.anchor, let g = model.store.garment(anchor) { text += " · with \(g.name)" }
        return text
    }

    private func suggest(_ owner: String, _ context: String) async {
        busy = context
        await model.suggest(owner: owner, context: context)
        busy = nil
    }
}

/// Small photos that open the garment.
struct GarmentThumbs: View {
    @Environment(AppModel.self) private var model
    let items: [Garment]

    var body: some View {
        ForEach(items) { g in
            Button { model.router.openGarment(g.id) } label: {
                GarmentPhoto(garment: g).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(g.name)
            .accessibilityHint("Opens the garment")
        }
    }
}

/// One outfit: thumbnails, names, Wildcard / styled notes, Wear this / Skip.
struct OutfitRow: View {
    @Environment(AppModel.self) private var model
    let owner: String
    let outfit: Outfit

    var body: some View {
        let items = outfit.garmentIDs.compactMap { model.store.garment($0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                GarmentThumbs(items: items)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(items.map(\.name).joined(separator: " + ")).font(.body)
                if outfit.wildcard { TagPill(text: "Wildcard") }
            }
            if outfit.wildcard {
                Text("Haven't worn in a while").font(.footnote).foregroundStyle(Hub.muted)
            } else if let note = outfit.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Hub.muted)
            }
            if outfit.styled {
                Label("Styled like the store photos", systemImage: Hub.Icon.sparkle)
                    .font(.footnote).foregroundStyle(Hub.accent)
            }
            if let response = outfit.response {
                Text(response == "skip" ? "Skipped" : "Chosen").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted)
            } else {
                HStack {
                    Button("Wear this") { model.respond(owner: owner, outfit: outfit, response: "wear") }
                        .buttonStyle(.small).accessibilityIdentifier("wear-this")
                    Button("Skip") { model.respond(owner: owner, outfit: outfit, response: "skip") }
                        .buttonStyle(.small).accessibilityIdentifier("skip-outfit")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("outfit-\(outfit.id)")
    }
}

/// "Still want the Navy cardigan?" (home.js `stillWantCards`): Keep · Store · Donate · Sell.
struct StillWantCard: View {
    @Environment(AppModel.self) private var model
    let garment: Garment

    var body: some View {
        if let ask = garment.v3.stillWant, model.permissions.canChangeLifecycle(garment) {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Still want the \(garment.name)?").font(.headline)
                    Text("Skipped \(ask.skips) times and not worn in \(ask.eligibleDays) days.")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                    FlowLayout {
                        ForEach([("keep", "Keep"), ("store", "Store"), ("donate", "Donate"), ("sell", "Sell")], id: \.0) { choice, label in
                            Button(label) { model.stillWant(garment, choice) }
                                .buttonStyle(.small)
                                .accessibilityHint(choice == "store" ? "Store for the season" : "")
                                .accessibilityIdentifier("still-want-\(choice)")
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("still-want-card")
        }
    }
}
