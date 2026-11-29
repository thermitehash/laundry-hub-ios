import SwiftUI

/// Wardrobe stats in Settings (v0.3.1): worn in the last 90 days, the five
/// longest unworn, best cost per wear, donated and sold this year.
struct WardrobeStatsSection: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: String?

    var body: some View {
        let p = model.permissions
        let owners = model.store.feedOwners
        if p.hasSuggestions, let owner = chosen.flatMap({ owners.contains($0) ? $0 : nil }) ?? owners.first {
            let stats = model.store.meta.stats[owner]
            let mine = model.store.garments.filter { $0.owner == owner }
            Section {
                if owners.count > 1 {
                    Picker("Person", selection: Binding(get: { owner }, set: { chosen = $0 })) {
                        ForEach(owners, id: \.self) { Text(model.store.personName($0)).tag($0) }
                    }
                }
                if let stats {
                    LabeledContent("Worn in the last 90 days", value: "\(stats.worn90dPct ?? 0)%")
                        .accessibilityIdentifier("stats-worn")
                    Text("\(stats.unworn90d) not worn (uniforms not counted)").font(.footnote).foregroundStyle(Hub.muted)
                } else {
                    Text("Stats appear after the next sync.").foregroundStyle(Hub.muted)
                }
                let unworn = longestUnworn(mine, stats: stats)
                if !unworn.isEmpty {
                    DisclosureGroup("Longest unworn") {
                        ForEach(unworn) { g in
                            garmentRow(g, detail: g.lastWorn.map { "last \(Format.ago($0))" } ?? "never worn")
                        }
                    }
                    .accessibilityIdentifier("stats-unworn")
                }
                let best = (stats?.bestCostPerWear ?? []).compactMap { model.store.garment($0) }.prefix(5)
                if !best.isEmpty {
                    DisclosureGroup("Best cost per wear") {
                        ForEach(Array(best)) { g in
                            garmentRow(g, detail: Format.money(g.v3.costPerWear, g.purchase?.currency ?? model.store.meta.wardrobe.currency)
                                .map { "\($0) a wear" } ?? "")
                        }
                    }
                }
                let year = Calendar.current.component(.year, from: .now)
                let gone = mine.filter { g in
                    guard g.lifecycle == Lifecycle.donated.rawValue || g.lifecycle == Lifecycle.sold.rawValue,
                          let changed = HADate.parse(g.v3.lifecycleChanged) else { return false }
                    return Calendar.current.component(.year, from: changed) == year
                }
                let donated = gone.filter { $0.lifecycle == Lifecycle.donated.rawValue }.count
                let sold = gone.filter { $0.lifecycle == Lifecycle.sold.rawValue }
                let earned = sold.compactMap { $0.v3.salePrice }.reduce(0, +)
                LabeledContent("Donated this year", value: "\(donated)")
                LabeledContent("Sold this year", value: sold.isEmpty ? "0"
                               : "\(sold.count)\(earned > 0 ? " · \(Format.money(earned, model.store.meta.wardrobe.currency) ?? "")" : "")")
            } header: {
                Text("Wardrobe stats")
            } footer: {
                // v0.3.9: stats (and their sensors) are per garment owner.
                if p.isAdmin, let unowned = model.store.meta.unownedGarments, unowned > 0 {
                    Text("\(unowned) \(unowned == 1 ? "garment has" : "garments have") no owner yet, so \(unowned == 1 ? "it isn't" : "they aren't") in anyone's stats.")
                        .accessibilityIdentifier("stats-unowned")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("stats-section")
        }
    }

    private func longestUnworn(_ garments: [Garment], stats: WardrobeStats?) -> [Garment] {
        let unworn = stats.map { Set($0.unwornIDs) }
        let pool = garments.filter { g in g.isActive && !g.uniform && (unworn?.contains(g.id) ?? true) }
        return Array(pool.sorted { a, b in
            switch (HADate.parse(a.lastWorn), HADate.parse(b.lastWorn)) {
            case (nil, nil): return a.created < b.created
            case (nil, _): return true
            case (_, nil): return false
            case let (x?, y?): return x < y
            }
        }.prefix(5))
    }

    private func garmentRow(_ g: Garment, detail: String) -> some View {
        Button { model.router.openGarment(g.id) } label: {
            HStack {
                GarmentPhoto(garment: g).frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
                Text(g.name).foregroundStyle(Hub.ink)
                Spacer()
                Text(detail).font(.footnote).foregroundStyle(Hub.muted)
            }
        }
    }
}

/// Wear & fit per person (v0.3.0): fit questions (opt-in), child mode, "Show fit
/// scores" (the server decides what it sends), the pile reminder, today's outfit
/// delivery and this phone's notifications. Weight and measurements stay in
/// Home Assistant: the app neither shows nor asks for them.
struct WearFitSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: String?

    var body: some View {
        let p = model.permissions
        let owners = model.store.feedOwners
        if p.hasFit || p.hasWearTracking || p.hasSuggestions, let owner = chosen.flatMap({ owners.contains($0) ? $0 : nil }) ?? owners.first {
            let s = model.store.ownerSettings(owner)
            Section {
                if owners.count > 1 {
                    Picker("Person", selection: Binding(get: { owner }, set: { chosen = $0 })) {
                        ForEach(owners, id: \.self) { Text(model.store.personName($0)).tag($0) }
                    }
                }
                if p.hasFit {
                    toggle("Fit check-ins", s.fitEnabled, id: "fit-enabled") { update(owner, ["fit_enabled": .bool($0)]) }
                    if s.fitEnabled {
                        toggle("Child (a “Still fits?” every 3 months)", s.child, id: "fit-child") { update(owner, ["child": .bool($0)]) }
                        toggle("Show fit scores", s.showFitScores, id: "fit-scores") { update(owner, ["show_fit_scores": .bool($0)]) }
                        if s.isFitPaused() {
                            Text("Paused until \(Format.day(s.fitPausedUntil ?? ""))").font(.footnote).foregroundStyle(Hub.muted)
                        }
                    }
                }
                if p.hasWearTracking {
                    toggle("Pile reminder", s.pileReminder.enabled, id: "pile-reminder") {
                        update(owner, ["pile_reminder": ["enabled": .bool($0)]])
                    }
                    if s.pileReminder.enabled {
                        DatePicker("Remind at", selection: timeBinding(s.pileReminder.time) { time in
                            update(owner, ["pile_reminder": ["time": .string(time)]])
                        }, displayedComponents: .hourAndMinute)
                    }
                }
                if p.hasSuggestions {
                    // v0.3.6, display only: the weather entity and when a day off's window ends.
                    if let weather = model.store.meta.weather {
                        LabeledContent("Weather", value: weather.name ?? weather.entity
                                       ?? weather.recommended.map { "None chosen (suggested: \($0.name ?? $0.entity ?? "?"))" } ?? "None chosen")
                            .accessibilityIdentifier("weather-entity")
                        if weather.entity != nil {
                            LabeledContent("Forecasts", value: weather.available ? weather.forecastTypes : "Unavailable")
                        }
                    }
                    if let evening = s.schedule?.evening {
                        LabeledContent("Evening ends at", value: evening).accessibilityIdentifier("evening-ends")
                    }
                    Picker("Today's outfit", selection: Binding(get: { s.schedule?.deliver ?? "off" }, set: { value in
                        update(owner, ["schedule": ["deliver": .string(value)]])
                    })) {
                        Text("Don't send").tag("off")
                        Text("In the morning").tag("morning")
                        Text("Before the shift").tag("before_shift")
                    }
                    .accessibilityIdentifier("suggest-deliver")
                    if s.schedule?.deliver == "morning" {
                        DatePicker("Morning", selection: timeBinding(s.schedule?.morning ?? "07:00") { time in
                            update(owner, ["schedule": ["morning": .string(time)]])
                        }, displayedComponents: .hourAndMinute)
                    }
                }
            } header: {
                Text("Wear & fit")
            } footer: {
                Text("Fit questions are neutral and opt-in. Answers, weight and measurements stay in Home Assistant and never appear in notifications.")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wear-fit-section")
        }
    }

    private func toggle(_ label: String, _ value: Bool, id: String, set: @escaping (Bool) -> Void) -> some View {
        Toggle(label, isOn: Binding(get: { value }, set: set)).accessibilityIdentifier(id)
    }

    private func update(_ owner: String, _ changes: [String: JSONValue]) {
        // Turning something on that notifies: the moment to ask for permission.
        let turnsOn = changes["fit_enabled"] == .bool(true) || changes["pile_reminder"]?["enabled"] == .bool(true)
            || (changes["schedule"]?["deliver"]?.stringValue).map { $0 != "off" } == true
        Task {
            await model.updateOwnerSettings(owner, changes)
            if turnsOn, model.settings.notificationMode != .off { model.notifications.replan(requestPermission: true) }
        }
    }

    private func timeBinding(_ text: String, set: @escaping (String) -> Void) -> Binding<Date> {
        Binding(get: {
            let (h, m) = DaySchedule.parseTime(text) ?? (20, 0)
            return Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: .now) ?? .now
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            set(String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0))
        })
    }
}

/// This phone's notifications (fit, pile, today's outfit, returns).
struct NotificationsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.permissions
        if p.hasFit || p.hasWearTracking || p.hasSuggestions || p.hasTryons {
            @Bindable var settings = model.settings
            Section {
                Picker("Notifications", selection: $settings.notificationMode) {
                    ForEach(NotificationMode.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("notification-mode")
            } footer: {
                Text("Automatic: this iPhone shows the fit question, the pile reminder, today's outfit and open returns, unless Home Assistant already sends them to you.")
            }
        }
    }
}

/// What this server can do among the v0.3 features, with "Needs Laundry Hub 0.3.x" for the rest.
struct ServerFeaturesSection: View {
    @Environment(AppModel.self) private var model

    static let features: [(String, String)] = [
        ("Wearing and the pile", Capability.wearTracking), ("Fit check-ins", Capability.fit),
        ("Today's outfit and stats", Capability.suggestions), ("Still want this?", Capability.donateSell),
        ("Tried & returned", Capability.tryons), ("Adding from a link or photos", Capability.smartAdd),
        ("Care suggestions", Capability.careSuggest), ("Washer settings per bin", Capability.washSettings),
        ("Wash a bin and loads", Capability.loads), ("Linked washer", Capability.washerLink),
        ("Pause and resume the washer", Capability.washerPause), ("Clean (to put away) count", Capability.cleanToPutAway),
    ]

    var body: some View {
        if model.store.apiInfo != nil {
            Section("Laundry Hub features") {
                ForEach(Self.features, id: \.1) { label, capability in
                    let on = model.store.apiInfo?.has(capability) == true
                    LabeledContent(label) {
                        Text(on ? "On" : model.needsNote(capability)).foregroundStyle(on ? Hub.ok : Hub.muted)
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("feature-\(capability)")
                }
            }
        }
    }
}
