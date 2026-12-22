import LaundryAPI
import SwiftUI

struct DayScheduleRoute: Hashable { let owner: String }

/// Settings → Days & suggestions (settings.js `weatherCard` and `scheduleForm`): the weather
/// suggestions use, and each person's days. Members see their own.
struct DayScheduleSection: View {
    @Environment(AppModel.self) private var model
    /// The weather entity is part of Laundry Hub's Configure page, as in the panel.
    let openOptions: () -> Void

    var body: some View {
        if model.permissions.hasSuggestions {
            Section {
                if let weather = model.store.meta.weather { weatherRows(weather) }
                ForEach(model.store.feedOwners, id: \.self) { owner in personRow(owner) }
            } header: {
                Text("Days & suggestions")
            } footer: {
                Text("Outfit suggestions use each person's work days, shift hours and the weather.")
            }
        }
    }

    @ViewBuilder private func weatherRows(_ weather: WeatherSource) -> some View {
        LabeledContent("Weather", value: weather.name ?? weather.entity ?? "None chosen")
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("weather-entity")
        if weather.entity != nil {
            LabeledContent("Forecasts", value: weather.available ? weather.forecastTypes : "Unavailable")
            if weather.available, !weather.hourly, !weather.twiceDaily {
                Text("No hourly or twice-daily forecast: suggestions use the current conditions.")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        } else {
            Text("Suggestions only know the weather when a weather source is chosen."
                 + (weather.recommended.flatMap { $0.name ?? $0.entity }.map { " Recommended: \($0)." } ?? ""))
                .font(.footnote).foregroundStyle(Hub.muted)
        }
        if model.permissions.isAdmin {
            Button(weather.entity == nil ? "Choose weather in Home Assistant" : "Change weather in Home Assistant", action: openOptions)
                .disabled(model.isDemo)
                .accessibilityIdentifier("weather-configure")
        }
    }

    private func personRow(_ owner: String) -> some View {
        Button { model.router.settingsPath.append(DayScheduleRoute(owner: owner)) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.store.personName(owner)).foregroundStyle(Hub.ink)
                    if let schedule = model.store.ownerSettings(owner).schedule {
                        Text(schedule.summary(time: ServerTime.text)).font(.footnote).foregroundStyle(Hub.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Hub.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("schedule-\(owner)")
    }
}

/// One person's days: where they come from, the shift, single changed days and when today's
/// outfit is sent. Save sends only what changed. It reads the server's current settings
/// first, so an old copy on this phone never overwrites an edit made in the panel.
struct DayScheduleView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let owner: String

    /// What the server has; nil until it answered.
    @State private var saved: DaySchedule?
    @State private var draft = DaySchedule()
    /// The rotation being edited, kept while Week is selected so switching back loses nothing.
    @State private var rotation: DaySchedule.Rotation?
    @State private var calendars: [CalendarChoice] = []
    @State private var calendarsLoaded = false
    @State private var newDay = Date.now
    @State private var newType = DayType.off
    @State private var saving = false
    @State private var failure: String?

    private var changes: [String: JSONValue] { saved.map { draft.changes(from: $0) } ?? [:] }

    var body: some View {
        Form {
            if let failure {
                Section { Text(failure).foregroundStyle(Hub.warn).accessibilityIdentifier("schedule-error") }
            }
            if saved != nil {
                daysSection
                if draft.daySource == .schedule { planSection }
                shiftSection
                changedDaysSection
                sendSection
            } else if failure != nil {
                Section { Button("Try again") { Task { await load() } } }
            } else {
                Section { HStack { ProgressView(); Text("Loading…").foregroundStyle(Hub.muted) } }
            }
        }
        .navigationTitle(model.store.personName(owner))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(changes.isEmpty || saving)
                    .accessibilityIdentifier("schedule-save")
            }
        }
        .disabled(saving)
        .task { if saved == nil { await load() } }
        .task(id: draft.daySource) { await loadCalendars() }
    }

    // MARK: Days

    private var daysSection: some View {
        Section {
            Picker("Days come from", selection: Binding(get: { draft.daySource }, set: { draft.source = $0.rawValue })) {
                ForEach(DaySource.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("schedule-source")
            if draft.daySource == .calendar {
                Picker("Calendar", selection: $draft.calendar) {
                    Text("None").tag(String?.none)
                    ForEach(calendarChoices) { Text($0.name).tag(String?.some($0.id)) }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("schedule-calendar")
                if calendarsLoaded, calendarChoices.isEmpty {
                    Text("No calendars found in Home Assistant.").font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            if draft.daySource != .schedule {
                Toggle("Work days are uniform days", isOn: $draft.uniform)
                    .accessibilityIdentifier("schedule-uniform")
            }
        } footer: {
            switch draft.daySource {
            case .schedule: EmptyView()
            case .calendar:
                Text("Events named “shift” or “work” are work days; “DMAT”, “deployment”, “travel” or “vacation” are away."
                     + (draft.calendar == nil ? " Until you choose a calendar, the weekly plan is used." : ""))
            case .inferred: Text("Each weekday follows what was worn on it over the last 8 weeks.")
            }
        }
    }

    /// Home Assistant's calendars, and the chosen one even when it isn't in the list.
    private var calendarChoices: [CalendarChoice] {
        guard let id = draft.calendar, !calendars.contains(where: { $0.id == id }) else { return calendars }
        return [CalendarChoice(id: id, name: CalendarChoice.fallbackName(id))] + calendars
    }

    private var planSection: some View {
        Section {
            Picker("Plan", selection: Binding(get: { draft.rotation != nil }, set: { useRotation($0) })) {
                Text("Weekly").tag(false)
                Text("Rotation").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("schedule-plan")
            if let pattern = draft.rotation?.pattern {
                DatePicker("Starting", selection: Binding(
                    get: { draft.rotation.flatMap { DaySchedule.day($0.anchor) } ?? .now },
                    set: { draft.rotation?.anchor = DaySchedule.dayString($0) }
                ), displayedComponents: .date)
                ForEach(pattern.indices, id: \.self) { index in
                    typePicker("Day \(index + 1)", id: "rotation-\(index + 1)", Binding(
                        get: { draft.rotation.flatMap { $0.pattern.indices.contains(index) ? $0.pattern[index] : nil } ?? "off" },
                        set: { draft.rotation?.pattern[index] = $0 }
                    ))
                }
                Stepper("Repeats every \(pattern.count) day\(pattern.count == 1 ? "" : "s")", value: Binding(
                    // Closures, not method references: Xcode 26.6's compiler crashes on `set: resizeRotation`.
                    get: { pattern.count }, set: { resizeRotation($0) }
                ), in: 1...DaySchedule.maxRotation)
                .accessibilityIdentifier("rotation-length")
            } else {
                ForEach(DaySchedule.weekdays, id: \.self) { day in
                    typePicker(Self.weekdayName(day), id: "week-\(day)", Binding(
                        get: { draft.planned(day) }, set: { draft.week[day] = $0 }
                    ))
                }
            }
        } footer: {
            Text(draft.rotation == nil ? "Pick Uniform for work days in uniform."
                 : "Repeats from the starting day, for shifts such as 24 hours on, 48 off. It's used instead of the week.")
        }
    }

    private func typePicker(_ label: String, id: String, _ selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            ForEach(DayType.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .accessibilityIdentifier(id)
    }

    private func useRotation(_ on: Bool) {
        if on {
            draft.rotation = rotation ?? .init(anchor: DaySchedule.dayString(.now), pattern: ["uniform", "off", "off"])
        } else {
            rotation = draft.rotation
            draft.rotation = nil
        }
    }

    private func resizeRotation(_ count: Int) {
        guard var pattern = draft.rotation?.pattern else { return }
        while pattern.count < count { pattern.append("off") }
        draft.rotation?.pattern = Array(pattern.prefix(count))
    }

    /// "mon" → "Monday", in the phone's language.
    private static func weekdayName(_ day: String) -> String {
        let index = DaySchedule.weekdays.firstIndex(of: day) ?? 0
        return Calendar.current.standaloneWeekdaySymbols[(index + 1) % 7]  // symbols start on Sunday
    }

    // MARK: Shift

    private var shiftSection: some View {
        Section {
            DatePicker("Shift starts", selection: ServerTime.binding(draft.shiftStart ?? "07:00") { draft.shiftStart = $0 },
                       displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("shift-start")
            // Laundry Hub 0.3.5 and later.
            if let hours = draft.shiftHours {
                Stepper("Shift length: \(DaySchedule.hoursText(hours)) hour\(hours == 1 ? "" : "s")",
                        value: Binding(get: { hours }, set: { draft.shiftHours = $0 }), in: 1...48)
                    .accessibilityIdentifier("shift-hours")
            }
        } header: {
            Text("Shift")
        } footer: {
            Text("On work days the forecast covers the shift: a calendar event's own start and end, otherwise these.")
        }
    }

    // MARK: Single days

    private var changedDaysSection: some View {
        Section {
            ForEach(draft.overrides.keys.sorted(), id: \.self) { day in
                HStack {
                    Text(DaySchedule.day(day)?.formatted(date: .abbreviated, time: .omitted) ?? day)
                    Spacer()
                    Text(draft.overrides[day].map { DayType(rawValue: $0)?.label ?? $0 } ?? "").foregroundStyle(Hub.muted)
                    Button { draft.overrides[day] = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .tint(Hub.muted)
                        .accessibilityLabel("Remove")
                        .accessibilityIdentifier("override-remove-\(day)")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("override-\(day)")
            }
            DatePicker("Day", selection: $newDay, displayedComponents: .date)
                .accessibilityIdentifier("override-day")
            Picker("Make it", selection: $newType) {
                ForEach(DayType.allCases) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("override-type")
            Button("Add this day") { draft.overrides[DaySchedule.dayString(newDay)] = newType.rawValue }
                .accessibilityIdentifier("override-add")
        } header: {
            Text("Change one day")
        } footer: {
            Text("A changed day beats the plan and the calendar. Tap Save when you're done.")
        }
    }

    // MARK: Today's outfit

    private var sendSection: some View {
        Section {
            Picker("Send a suggestion", selection: $draft.deliver) {
                Text("Never").tag("off")
                Text("In the morning").tag("morning")
                Text("An hour before the shift").tag("before_shift")
            }
            .accessibilityIdentifier("suggest-deliver")
            DatePicker("Morning", selection: ServerTime.binding(draft.morning) { draft.morning = $0 },
                       displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("schedule-morning")
            // Laundry Hub 0.3.6 and later.
            if let evening = draft.evening {
                DatePicker("Evening ends at", selection: ServerTime.binding(evening) { draft.evening = $0 },
                           displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("evening-ends")
            }
        } header: {
            Text("Today's outfit")
        } footer: {
            Text("On days off the forecast covers the morning until the evening time.")
        }
    }

    // MARK: Load and save

    private func load() async {
        failure = nil
        switch await model.smartCall(.ownerSettings(owner: owner)) {
        case .failure(let error): failure = error.message
        case .success(let result):
            guard let schedule = (try? result.decode(OwnerSettings.self))?.schedule else {
                failure = "Home Assistant didn't send this person's days."
                return
            }
            draft = schedule
            saved = schedule
        }
    }

    private func loadCalendars() async {
        guard draft.daySource == .calendar, !calendarsLoaded, let client = model.engine?.client else { return }
        if let found = try? await client.calendars() {
            calendars = found
            calendarsLoaded = true
        }
    }

    private func save() {
        let changes = changes
        saving = true
        failure = nil
        Task {
            failure = await model.saveSchedule(owner, changes)
            saving = false
            if failure == nil { dismiss() }
        }
    }
}
