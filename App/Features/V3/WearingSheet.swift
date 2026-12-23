import LaundryAPI
import SwiftUI

/// "What are you wearing?" (home.js `wearingSheet`, Laundry Hub 0.3.28): tap what's on, Standby
/// pile first, then the closet, then everything else. It stays on the outfit card until midnight.
struct WearingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let owner: String
    /// The signed-in person, or the only one: "you" instead of a name.
    let isMe: Bool

    @State private var picked: [String]
    @State private var search = ""
    @State private var saving = false
    @State private var failure: String?

    /// - Parameter picked: what starts selected (today's pick, or the suggestion they chose).
    init(owner: String, isMe: Bool, picked: [String]) {
        self.owner = owner
        self.isMe = isMe
        _picked = State(initialValue: picked)
    }

    var body: some View {
        let mine = model.store.activeGarments.filter { $0.owner == owner }
        let shown = mine.filter(matches)
        let hasPick = model.store.wearing(owner) != nil
        List {
            // In the list, where it can wrap: between Cancel and Clear it was cut off.
            Text(isMe ? "What are you wearing?" : "What is \(model.firstName(owner)) wearing?")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            if mine.isEmpty {
                Text("No garments yet. Add some to pick from.").foregroundStyle(Hub.muted)
            } else if shown.isEmpty {
                Text("Nothing matches “\(search)”.").foregroundStyle(Hub.muted)
            }
            section("Wearing now", id: "on", shown.filter(\.isBeingWorn))  // v0.3.31
            section("Standby pile", id: "pile", shown.filter { $0.isOut && !$0.isBeingWorn })
            section("Closet", id: "closet", shown.filter { $0.garmentState == .putAway })
            section("Somewhere else", id: "other", shown.filter { !$0.isOut && $0.garmentState != .putAway })
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search garments")
        .navigationTitle("Wearing today")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            if hasPick {
                ToolbarItem(placement: .destructiveAction) {
                    Button("Clear") { save([]) }
                        .disabled(saving)
                        .accessibilityHint("Goes back to suggestions")
                        .accessibilityIdentifier("wearing-clear")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .interactiveDismissDisabled(saving)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Hub.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("wearing-error")
            } else {
                Text("The outfit card shows this until midnight.").font(.footnote).foregroundStyle(Hub.muted)
            }
            Button { save(picked) } label: {
                Text(saving ? "Saving…" : picked.isEmpty ? "Pick what's on" : picked.count == 1 ? "Wearing this" : "Wearing these \(picked.count)")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: Hub.touch)
            }
            .buttonStyle(.borderedProminent)
            .disabled(picked.isEmpty || saving)
            .accessibilityIdentifier("wearing-save")
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private func section(_ title: String, id: String, _ garments: [Garment]) -> some View {
        if !garments.isEmpty {
            Section(title) {
                ForEach(garments) { garment in row(garment, section: id) }
            }
        }
    }

    private func row(_ garment: Garment, section: String) -> some View {
        let isOn = picked.contains(garment.id)
        return Button { toggle(garment.id) } label: {
            HStack(spacing: 12) {
                GarmentPhoto(garment: garment).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(garment.name)
                    if section != "pile", section != "on" {
                        Text(garment.whereText).font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(isOn ? Hub.accent : Hub.muted)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .tint(Hub.ink)
        .disabled(saving || (!isOn && picked.count >= WearingToday.maxGarments))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("wearing-\(section)-\(garment.id)")
    }

    private func matches(_ garment: Garment) -> Bool {
        let text = "\(garment.name) \(garment.brand ?? "")".lowercased()
        return search.lowercased().split(separator: " ").allSatisfy { text.contains($0) }
    }

    private func toggle(_ id: String) {
        failure = nil
        if let index = picked.firstIndex(of: id) { picked.remove(at: index) } else { picked.append(id) }
    }

    private func save(_ garments: [String]) {
        saving = true
        failure = nil
        Task {
            failure = await model.setWearing(owner: owner, garments: garments)
            saving = false
            if failure == nil { dismiss() }
        }
    }
}
