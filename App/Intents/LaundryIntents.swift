import AppIntents
import Foundation

/// A garment from the shared cache, for Shortcuts and Siri.
struct GarmentEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Garment"
    static let defaultQuery = GarmentQuery()

    var id: String
    var name: String
    var whereText: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(whereText)")
    }

    @MainActor
    init(_ garment: Garment, store: LaundryStore) {
        id = garment.id
        name = garment.name
        whereText = IntentText.location(garment, store: store)
    }
}

struct GarmentQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [GarmentEntity] {
        let store = await IntentText.readyStore()
        return identifiers.compactMap { store.garment($0) }.map { GarmentEntity($0, store: store) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [GarmentEntity] {
        let store = await IntentText.readyStore()
        var filters = ClosetFilters()
        filters.query = string
        return store.query.filtered(filters).prefix(20).map { GarmentEntity($0, store: store) }
    }

    @MainActor
    func suggestedEntities() async throws -> [GarmentEntity] {
        let store = await IntentText.readyStore()
        return store.activeGarments.prefix(30).map { GarmentEntity($0, store: store) }
    }
}

enum IntentText {
    @MainActor
    static func readyStore() async -> LaundryStore {
        let model = AppModel.shared
        if model.phase == .launching { await model.launch() }
        return model.store
    }

    @MainActor
    static func location(_ g: Garment, store: LaundryStore) -> String {
        if g.missing { return "missing — not seen in \(store.meta.missingAfterDays) days" }
        switch g.garmentState {
        case .putAway: return "in \(Station.label(g.location))"
        case .inWash: return "in the wash (\(store.zoneName(g.washBin)))"
        case .drying: return "drying (\(store.zoneName(g.dryType)))"
        case .new: return "not placed yet"
        case .wearing: return g.v3.out?.pile == true ? "out, could be worn again" : "being worn"
        }
    }
}

struct WhereIsGarmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Where Is Garment"
    static let description = IntentDescription("Find out where a garment is, from Laundry Hub's saved data.")

    @Parameter(title: "Garment") var garment: GarmentEntity

    static var parameterSummary: some ParameterSummary { Summary("Where is \(\.$garment)?") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let store = await IntentText.readyStore()
        guard let g = store.garment(garment.id) else { throw IntentError.notFound }
        let answer = "\(g.name) is \(IntentText.location(g, store: store))."
        return .result(value: answer, dialog: "\(answer)")
    }
}

struct WhatsInTheWashIntent: AppIntent {
    static let title: LocalizedStringResource = "What's in the Wash"
    static let description = IntentDescription("Counts per wash bin, and what's drying.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let store = await IntentText.readyStore()
        let garments = store.activeGarments
        let inWash = garments.filter { $0.garmentState == .inWash }
        let bins = store.washBins.compactMap { bin -> String? in
            let n = inWash.filter { $0.washBin == bin.id }.count
            return n > 0 ? "\(n) in \(bin.name)" : nil
        }
        let drying = garments.filter { $0.garmentState == .drying }.count
        var parts = bins.isEmpty ? ["Nothing in the wash"] : bins
        if drying > 0 { parts.append("\(drying) drying") }
        let answer = parts.joined(separator: ", ") + "."
        return .result(value: answer, dialog: "\(answer)")
    }
}

enum MoveTarget: String, AppEnum {
    case closet1 = "closet_1", closet2 = "closet_2", wash = "in_wash", drying

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Location"
    static let caseDisplayRepresentations: [MoveTarget: DisplayRepresentation] = [
        .closet1: "Closet 1", .closet2: "Closet 2", .wash: "the wash", .drying: "drying",
    ]
}

/// Admins (set_location) and owners (a phone-tap action on their own garment).
struct MoveGarmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Move Garment"
    static let description = IntentDescription("Move a garment to a closet, the wash or drying. Sent through the outbox.")

    @Parameter(title: "Garment") var garment: GarmentEntity
    @Parameter(title: "To") var target: MoveTarget

    static var parameterSummary: some ParameterSummary { Summary("Move \(\.$garment) to \(\.$target)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = await IntentText.readyStore()
        let model = AppModel.shared
        guard let g = store.garment(garment.id), let engine = model.engine else { throw IntentError.notFound }
        let permissions = store.permissions
        // v0.2.8: an untagged garment has no tag or location: wash → To laundry, anything else → Clean.
        if !g.isTagged {
            guard permissions.canManageTags(g) else { throw IntentError.notAllowed }
            engine.perform(.manualState(g.id, target == .wash ? "to_laundry" : "put_away"), label: "updating \(g.name)")
            await engine.flushOutbox()
            return .result(dialog: target == .wash ? "Marked \(g.name) as in the laundry." : "Marked \(g.name) as clean.")
        }
        guard permissions.canMove(g) else { throw IntentError.notAllowed }
        if permissions.canSetLocation(g), let location = LocationKey(rawValue: target.rawValue) {
            engine.perform(.setLocation(g.id, location), label: "moving \(g.name)")
        } else if let uid = g.uids.first {
            let action = switch target {
            case .closet1: "put_away:closet_1"
            case .closet2: "put_away:closet_2"
            case .wash: "in_wash:\(g.washBin)"
            case .drying: "drying:\(g.dryType)"
            }
            engine.applyTap(uid: uid, action: TapAction(id: action))
        }
        await engine.flushOutbox()
        let queued = store.outboxCount > 0 ? " It'll be sent when Home Assistant is reachable." : ""
        return .result(dialog: "Moved \(g.name) to \(MoveTarget.caseDisplayRepresentations[target]?.title ?? "").\(queued)")
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notFound, notAllowed
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notFound: "That garment isn't in Laundry Hub on this phone. Open the app to sync."
        case .notAllowed: "You can only move your own garments."
        }
    }
}

struct LaundryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ScanLaundryTagIntent(), phrases: ["Scan laundry tag with \(.applicationName)", "\(.applicationName) scan tag", "Scan a tag with \(.applicationName)"],
                    shortTitle: "Scan Laundry Tag", systemImageName: "wave.3.right.circle")
        AppShortcut(intent: WhereIsGarmentIntent(), phrases: ["Where is \(\.$garment) in \(.applicationName)", "Find a garment in \(.applicationName)"],
                    shortTitle: "Where Is", systemImageName: "magnifyingglass")
        AppShortcut(intent: WhatsInTheWashIntent(), phrases: ["What's in the wash in \(.applicationName)", "Ask \(.applicationName) what's in the wash"],
                    shortTitle: "What's in the Wash", systemImageName: "washer")
        AppShortcut(intent: MoveGarmentIntent(), phrases: ["Move a garment with \(.applicationName)"],
                    shortTitle: "Move Garment", systemImageName: "arrow.right.circle")
    }
}
