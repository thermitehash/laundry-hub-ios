import Foundation
import LaundryAPI
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What the widgets show, written to the App Group whenever the cache
/// changes. Small and decoded in microseconds, so widget timelines never open
/// the SwiftData store.
public struct WidgetSummary: Codable, Sendable, Hashable {
    public struct BinCount: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var color: [Int]
        public var count: Int

        public init(id: String, name: String, color: [Int], count: Int) {
            self.id = id
            self.name = name
            self.color = color
            self.count = count
        }
    }

    public var signedIn: Bool
    public var updatedAt: Date
    public var inWash: [BinCount]
    public var drying: Int
    public var oldestDrying: Date?
    public var missing: Int
    /// v0.3: only when the server has the out pile.
    public var out: Int?
    public var garmentCount: Int

    public init(signedIn: Bool, updatedAt: Date, inWash: [BinCount], drying: Int, oldestDrying: Date?,
                missing: Int, out: Int?, garmentCount: Int) {
        self.signedIn = signedIn
        self.updatedAt = updatedAt
        self.inWash = inWash
        self.drying = drying
        self.oldestDrying = oldestDrying
        self.missing = missing
        self.out = out
        self.garmentCount = garmentCount
    }

    public var inWashTotal: Int { inWash.reduce(0) { $0 + $1.count } }

    public static let placeholder = WidgetSummary(
        signedIn: true, updatedAt: .now,
        inWash: [BinCount(id: "darks", name: "Darks", color: [40, 40, 160], count: 4),
                 BinCount(id: "lights", name: "Lights & whites", color: [255, 255, 255], count: 2),
                 BinCount(id: "colors", name: "Colors", color: [255, 160, 0], count: 1)],
        drying: 2, oldestDrying: .now.addingTimeInterval(-3 * 3600), missing: 1, out: nil, garmentCount: 16
    )

    public static let signedOut = WidgetSummary(signedIn: false, updatedAt: .now, inWash: [], drying: 0,
                                                oldestDrying: nil, missing: 0, out: nil, garmentCount: 0)

    @MainActor
    public static func make(from store: LaundryStore, now: Date = .now) -> WidgetSummary {
        let garments = store.activeGarments
        let inWash = garments.filter { $0.garmentState == .inWash }
        let drying = garments.filter { $0.garmentState == .drying }
        return WidgetSummary(
            signedIn: store.hasData,
            updatedAt: store.lastSync ?? now,
            inWash: store.washBins.map { bin in
                BinCount(id: bin.id, name: bin.name, color: bin.color, count: inWash.filter { $0.washBin == bin.id }.count)
            },
            drying: drying.count,
            oldestDrying: drying.compactMap(\.dryingSince).min(),
            missing: garments.filter(\.missing).count,
            out: store.permissions.showsOutPile ? garments.filter { $0.outSince != nil }.count : nil,
            garmentCount: garments.count
        )
    }

    // MARK: Storage

    public static func url(appGroup: String?) -> URL {
        let base = appGroup.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "widget-summary.json")
    }

    public static func load(appGroup: String?) -> WidgetSummary? {
        guard let data = try? Data(contentsOf: url(appGroup: appGroup)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSummary.self, from: data)
    }

    /// Write and reload widget timelines (only when something changed).
    public func save(appGroup: String?) {
        if WidgetSummary.load(appGroup: appGroup)?.sameCounts(as: self) == true { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return }
        let url = WidgetSummary.url(appGroup: appGroup)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        #if canImport(WidgetKit) && os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func sameCounts(as other: WidgetSummary) -> Bool {
        signedIn == other.signedIn && inWash == other.inWash && drying == other.drying
            && oldestDrying == other.oldestDrying && missing == other.missing && out == other.out
            && garmentCount == other.garmentCount
    }
}
