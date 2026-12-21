import LaundryAPI
import SwiftUI

// Laundry Hub 0.3.19 (app 1.12): add, rename and delete closets and wash bins
// (capabilities `manage_closets`, `manage_bins`, admins). Deleting moves
// everything inside first, to where the admin picks, then asks once more.

/// The panel's eight bin colors (settings.js BIN_COLORS).
enum BinColors {
    static let all: [[Int]] = [[40, 40, 120], [232, 228, 216], [42, 157, 143], [192, 57, 43],
                               [201, 160, 220], [244, 162, 97], [108, 117, 125], [29, 53, 87]]
}

extension AppModel {
    /// Garments put away in a closet (tagged and untagged), from the cache.
    func closetCount(_ id: String) -> Int {
        store.garments.filter { $0.isActive && $0.garmentState == .putAway && $0.location == id }.count
    }

    /// Garments using a wash bin, and how many of them are in the wash now.
    func binCounts(_ id: String) -> (all: Int, inWash: Int) {
        let users = store.garments.filter { $0.washBin == id }
        return (users.count, users.filter { $0.garmentState == .inWash }.count)
    }

    func addCloset(_ name: String) async -> Bool {
        guard await call(.closetCreate(name: name)) != nil else { return false }
        showToast("\(name) added")
        return true
    }

    /// v0.3.20 (closet_people): exactly these people's default closet.
    func assignCloset(_ id: String, people: [String]) async -> Bool {
        await call(.closetAssign(id, people: people)) != nil
    }

    /// "Heather, Sam" for a closet's people (v0.3.20), or nil.
    func closetPeopleLine(_ closet: Zone) -> String? {
        closet.people.isEmpty ? nil : closet.people.map { store.personName($0) }.joined(separator: ", ")
    }

    func renameCloset(_ id: String, _ name: String) async -> Bool {
        guard await call(.closetRename(id, name: name)) != nil else { return false }
        showToast("Renamed to \(name)")
        return true
    }

    /// `moveTo`: a closet id, `""` for not put away, nil when it's empty.
    func deleteCloset(_ closet: Zone, moveTo: String?) async -> Bool {
        guard let result = await call(.closetDelete(closet.id, moveTo: moveTo)) else { return false }
        let moved = result["moved"]?.intValue ?? 0
        showToast(moved > 0 ? "Moved \(moved) and deleted \(closet.name)" : "\(closet.name) deleted")
        return true
    }

    /// A bin change reloads Laundry Hub on the server (bins are config subentries);
    /// catch up once it's back, as the panel reloads its page.
    private func catchUpAfterReload() {
        Task { [weak self] in
            for delay in [2, 5] {
                try? await Task.sleep(for: .seconds(delay))
                await self?.engine?.refresh()
            }
        }
    }

    func addBin(_ name: String, color: [Int], copyFrom: String?) async -> Bool {
        guard await call(.zoneCreate(type: ZoneType.washBin, name: name, color: color, copyFrom: copyFrom)) != nil else { return false }
        showToast("\(name) added")
        catchUpAfterReload()
        return true
    }

    func updateBin(_ id: String, name: String?, color: [Int]?) async -> Bool {
        guard name != nil || color != nil else { return true }
        guard await call(.zoneUpdate(id, name: name, color: color)) != nil else { return false }
        catchUpAfterReload()
        return true
    }

    func deleteBin(_ bin: Zone, moveTo: String?) async -> Bool {
        guard let result = await call(.zoneRemove(bin.id, moveTo: moveTo)) else { return false }
        let moved = result["moved"]?.intValue ?? 0
        showToast(moved > 0 ? "Moved \(moved) and deleted \(bin.name)" : "\(bin.name) deleted")
        catchUpAfterReload()
        return true
    }
}

private func plural(_ n: Int) -> String { "\(n) garment\(n == 1 ? "" : "s")" }

// MARK: - Settings → Closets

/// Settings → Closets: every closet with its count. Admins on 0.3.19 rename,
/// add and delete; everyone else sees the list.
struct ClosetsSection: View {
    @Environment(AppModel.self) private var model
    /// The sheet itself is on Settings' List: a `.sheet` on a Section is applied to every row,
    /// and the copies close each other's sheet right after it opens.
    @Binding var editing: ClosetEdit?

    struct ClosetEdit: Identifiable { var closet: Zone?; var id: String { closet?.id ?? "new" } }

    var body: some View {
        let manage = model.permissions.canManageClosets
        Section {
            ForEach(model.store.closets) { closet in
                let row = HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(closet.name).foregroundStyle(Hub.ink)
                        if let who = model.closetPeopleLine(closet) {
                            Text(who).font(.footnote).foregroundStyle(Hub.muted)
                                .accessibilityIdentifier("closet-people-\(closet.id)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(plural(model.closetCount(closet.id))).font(.footnote).foregroundStyle(Hub.muted)
                    if manage { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted) }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
                if manage {
                    Button { editing = ClosetEdit(closet: closet) } label: { row }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("closet-\(closet.id)")
                } else {
                    row.accessibilityElement(children: .combine)
                }
            }
            if manage {
                Button { editing = ClosetEdit(closet: nil) } label: { Label("Add closet", systemImage: "plus") }
                    .accessibilityIdentifier("add-closet")
            }
        } header: { Text("Closets") } footer: {
            if manage { Text("Tap a closet to rename or delete it. Garments in a closet you delete move where you choose first.") }
        }
    }
}

/// Add or rename a closet; "Delete closet…" opens the move step.
struct ClosetEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let closet: Zone?
    @State private var name = ""
    @State private var people: [String] = []
    @State private var saving = false
    @State private var deleting = false

    var trimmed: String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    var peopleChanged: Bool { closet.map { Set($0.people) != Set(people) } ?? false }
    var nameChanged: Bool { trimmed != closet?.name }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Closet name", text: $name, prompt: Text("Hall closet"))
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("closet-name")
                }
                // v0.3.20 (closet_people): whose closet, i.e. their default closet.
                if let closet, model.permissions.canAssignClosets, !model.store.meta.persons.isEmpty {
                    Section {
                        ForEach(model.store.meta.persons, id: \.entityID) { person in
                            let on = people.contains(person.entityID)
                            let elsewhere = model.store.closets.first { $0.id != closet.id && $0.people.contains(person.entityID) }
                            Button {
                                if on { people.removeAll { $0 == person.entityID } } else { people.append(person.entityID) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(person.name).foregroundStyle(Hub.ink)
                                        if let elsewhere, !on {
                                            Text("Now: \(elsewhere.name)").font(.footnote).foregroundStyle(Hub.muted)
                                        }
                                    }
                                    Spacer()
                                    if on { Image(systemName: "checkmark").foregroundStyle(Hub.accent) }
                                }
                                .frame(minHeight: Hub.touch)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .accessibilityIdentifier("closet-person-\(person.entityID)")
                        }
                    } header: { Text("Whose closet") } footer: {
                        Text("Their default closet: Back to closet puts their clothes here. Each person has one closet; picking someone moves them from their other one.")
                    }
                }
                if let closet {
                    let count = model.closetCount(closet.id)
                    Section {
                        Button {
                            dismiss()
                            model.router.drill(.closet(closet.id))
                        } label: {
                            HStack {
                                Text(plural(count)).foregroundStyle(Hub.ink)
                                Spacer()
                                Text("Show").foregroundStyle(Hub.muted)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted)
                            }
                        }
                        .disabled(count == 0)
                    } header: { Text("In this closet") } footer: {
                        Text("Renaming changes the name everywhere: the app, the Home Assistant panel and notifications. Garments stay put.")
                    }
                    Section {
                        Button("Delete closet…", role: .destructive) { deleting = true }
                            .frame(maxWidth: .infinity)
                            .disabled(model.store.closets.count <= 1)
                            .accessibilityIdentifier("closet-delete")
                    } footer: {
                        if model.store.closets.count <= 1 { Text("Keep at least one closet.") }
                    }
                }
            }
            .navigationTitle(closet?.name ?? "New closet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(closet == nil ? "Add" : "Save") {
                        Task {
                            saving = true
                            let ok: Bool
                            if let closet {
                                var done = true
                                if nameChanged { done = await model.renameCloset(closet.id, trimmed) }
                                if done, peopleChanged { done = await model.assignCloset(closet.id, people: people) }
                                ok = done
                            } else { ok = await model.addCloset(trimmed) }
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(trimmed.isEmpty || trimmed.count > 40 || (!nameChanged && !peopleChanged) || saving)
                    .accessibilityIdentifier("closet-save")
                }
            }
            .navigationDestination(isPresented: $deleting) {
                if let closet { ClosetDeleteView(closet: closet) { dismiss() } }
            }
        }
        .onAppear {
            if name.isEmpty { name = closet?.name ?? "" }
            if people.isEmpty { people = closet?.people ?? [] }
        }
    }
}

/// Where a deleted closet's garments go: another closet, or "Not put away".
struct ClosetDeleteView: View {
    @Environment(AppModel.self) private var model
    let closet: Zone
    let done: () -> Void
    @State private var moveTo: String?
    @State private var confirming = false
    @State private var working = false

    var body: some View {
        let count = model.closetCount(closet.id)
        let others = model.store.closets.filter { $0.id != closet.id }
        let target = moveTo ?? others.first?.id ?? ""
        let targetName = target.isEmpty ? "Not put away" : others.first { $0.id == target }?.name ?? ""
        Form {
            Section {
                Label {
                    if count == 0 {
                        Text("\(closet.name) is empty.")
                    } else {
                        Text("\(plural(count)) \(count == 1 ? "is" : "are") in \(closet.name).").bold()
                            + Text(" Choose where they go before the closet is deleted.")
                    }
                } icon: { Image(systemName: "shippingbox") }
            }
            if count > 0 {
                Section {
                    ForEach(others) { other in
                        radio(other.name, detail: "\(model.closetCount(other.id)) now", on: target == other.id) { moveTo = other.id }
                            .accessibilityIdentifier("move-to-\(other.id)")
                    }
                    radio("Not put away", detail: "clean, no closet", on: target.isEmpty) { moveTo = "" }
                        .accessibilityIdentifier("move-to-none")
                } header: { Text("Move them to") } footer: {
                    Text("Only garments put away in \(closet.name) move. Garments out, in the wash or drying keep going; when they come back they go to \(others.first?.name ?? "the first closet").")
                }
            }
            Section {
                Button(role: .destructive) { confirming = true } label: {
                    Text(count == 0 ? "Delete \(closet.name)" : "Move \(count) and delete \(closet.name)")
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: Hub.touch)
                }
                .buttonStyle(.borderedProminent).tint(Hub.problem)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .disabled(working)
                .accessibilityIdentifier("closet-delete-confirm")
            }
        }
        .navigationTitle("Delete \(closet.name)")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete \(closet.name)?", isPresented: $confirming) {
            Button(count == 0 ? "Delete" : "Move and delete", role: .destructive) {
                Task {
                    working = true
                    let ok = await model.deleteCloset(closet, moveTo: count == 0 ? nil : target)
                    working = false
                    if ok { done() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(count == 0 ? "This can't be undone." : "\(plural(count)) move to \(targetName), then \(closet.name) is deleted. This can't be undone.")
        }
    }
}

/// One choice of a radio list (the panel's radios).
@ViewBuilder
func radio(_ title: String, detail: String, dot: [Int]? = nil, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 12) {
            Image(systemName: on ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(on ? Hub.accent : Hub.muted)
                .font(.title3)
            if let dot { ZoneDot(dot, size: 14) }
            Text(title).foregroundStyle(Hub.ink).frame(maxWidth: .infinity, alignment: .leading)
            Text(detail).font(.footnote).foregroundStyle(Hub.muted)
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
}

// MARK: - Wash bins

/// The eight colors as round swatches (the current one ringed).
struct BinColorPicker: View {
    @Binding var color: [Int]

    var body: some View {
        let choices = BinColors.all.contains(color) ? BinColors.all : BinColors.all + [color]
        HStack(spacing: 10) {
            ForEach(choices, id: \.self) { c in
                Button { color = c } label: {
                    ZoneDot(c, size: 28)
                        .padding(3)
                        .overlay(Circle().stroke(c == color ? Hub.accent : .clear, lineWidth: 2.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(BinColors.all.firstIndex(of: c).map { String($0 + 1) } ?? "current")")
                .accessibilityAddTraits(c == color ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Settings → "Add wash bin": name, color and whose washer settings to start from.
struct BinAddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = BinColors.all[5]
    @State private var copyFrom = ""
    @State private var saving = false

    var trimmed: String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Bin name", text: $name, prompt: Text("Towels"))
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("bin-name")
                }
                Section("Color") { BinColorPicker(color: $color) }
                Section {
                    Picker("Start from", selection: $copyFrom) {
                        Text("Defaults").tag("")
                        ForEach(model.store.washBins) { Text($0.name).tag($0.id) }
                    }
                } header: { Text("Washer settings") } footer: {
                    Text("The new bin copies the washer settings of the bin you pick. Change them after it's added.")
                }
            }
            .navigationTitle("New wash bin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            saving = true
                            let ok = await model.addBin(trimmed, color: color, copyFrom: copyFrom.isEmpty ? nil : copyFrom)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(trimmed.isEmpty || trimmed.count > 40 || saving)
                    .accessibilityIdentifier("bin-add")
                }
            }
        }
        .onAppear { if copyFrom.isEmpty { copyFrom = model.store.washBins.first?.id ?? "" } }
    }
}

/// Where a deleted bin's garments go (every garment using it, in the wash ones too).
struct BinDeleteView: View {
    @Environment(AppModel.self) private var model
    let bin: Zone
    let done: () -> Void
    @State private var moveTo: String?
    @State private var confirming = false
    @State private var working = false

    var body: some View {
        let counts = model.binCounts(bin.id)
        let count = max(counts.all, bin.usage)
        let others = model.store.washBins.filter { $0.id != bin.id }
        let target = moveTo ?? others.first?.id ?? ""
        let targetName = others.first { $0.id == target }?.name ?? ""
        Form {
            Section {
                Label {
                    if count == 0 {
                        Text("No garments wash in \(bin.name).")
                    } else {
                        Text("\(plural(count)) wash in \(bin.name)").bold()
                            + Text("\(counts.inWash > 0 ? ", \(counts.inWash) of them in the wash now" : ""). Choose their new bin before \(bin.name) is deleted.")
                    }
                } icon: { Image(systemName: "basket") }
            }
            if count > 0 {
                Section {
                    ForEach(others) { other in
                        radio(other.name, detail: "\(max(model.binCounts(other.id).all, other.usage)) now", dot: other.color,
                              on: target == other.id) { moveTo = other.id }
                            .accessibilityIdentifier("move-to-\(other.id)")
                    }
                } header: { Text("Move them to") } footer: {
                    Text("All \(count) change bin\(counts.inWash > 0 ? ", including the \(counts.inWash) in the wash now (they show under \(targetName))" : ""). Care suggestions that pointed at \(bin.name) point at \(targetName).")
                }
            }
            Section {
                Button(role: .destructive) { confirming = true } label: {
                    Text(count == 0 ? "Delete \(bin.name)" : "Move \(count) and delete \(bin.name)")
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: Hub.touch)
                }
                .buttonStyle(.borderedProminent).tint(Hub.problem)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .disabled(working || others.isEmpty)
                .accessibilityIdentifier("bin-delete-confirm")
            }
        }
        .navigationTitle("Delete \(bin.name)")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete \(bin.name)?", isPresented: $confirming) {
            Button(count == 0 ? "Delete" : "Move and delete", role: .destructive) {
                Task {
                    working = true
                    let ok = await model.deleteBin(bin, moveTo: count == 0 ? nil : target)
                    working = false
                    if ok { done() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(count == 0 ? "This can't be undone." : "\(plural(count)) move to \(targetName), then \(bin.name) is deleted. This can't be undone.")
        }
    }
}
