import Foundation
import LaundryAPI
import SwiftData

/// One cached server record (garment, zone, unknown tag, purchase card),
/// stored as the server's JSON so new server fields survive a round trip.
@Model
public final class CachedRecord {
    #Unique<CachedRecord>([\.key])
    #Index<CachedRecord>([\.kind])

    public var key: String
    public var kind: String
    public var recordID: String
    public var rev: Int
    public var json: Data

    public init(kind: RecordKind, recordID: String, rev: Int, json: Data) {
        key = Self.key(kind, recordID)
        self.kind = kind.rawValue
        self.recordID = recordID
        self.rev = rev
        self.json = json
    }

    public static func key(_ kind: RecordKind, _ id: String) -> String { "\(kind.rawValue):\(id)" }
}

/// A write waiting to reach Home Assistant, sent strictly in `seq` order.
@Model
public final class OutboxEntry {
    #Unique<OutboxEntry>([\.seq])

    public var seq: Int
    public var createdAt: Date
    /// Encoded `LaundryCommand` (without `if_rev`; that's `ifRev`).
    public var command: Data
    public var ifRev: Int?
    /// Bulk commands: `{garment_id: rev}` for `if_revs`.
    public var ifRevs: Data?
    /// "write", "tap" (expires after 10 minutes) or "photo" (multipart upload).
    public var kind: String
    /// Human label for banners ("your edit to Navy cardigan").
    public var label: String
    public var garmentID: String?
    /// Photo uploads: JPEG file name in the outbox photo directory.
    public var photoFile: String?
    public var attempts: Int

    public init(seq: Int, command: LaundryCommand, ifRev: Int?, ifRevs: [String: Int] = [:], kind: OutboxKind,
                label: String, garmentID: String?, photoFile: String? = nil, createdAt: Date = .now) {
        self.seq = seq
        self.ifRevs = ifRevs.isEmpty ? nil : try? JSONEncoder().encode(ifRevs)
        self.createdAt = createdAt
        self.command = (try? JSONEncoder.laundry.encode(command)) ?? Data()
        self.ifRev = ifRev
        self.kind = kind.rawValue
        self.label = label
        self.garmentID = garmentID
        self.photoFile = photoFile
        attempts = 0
    }

    public var decodedCommand: LaundryCommand? { try? JSONDecoder.laundry.decode(LaundryCommand.self, from: command) }
    public var outboxKind: OutboxKind { OutboxKind(rawValue: kind) ?? .write }
    public var decodedIfRevs: [String: Int] {
        ifRevs.flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
    }

    public func setCommand(_ command: LaundryCommand) {
        self.command = (try? JSONEncoder.laundry.encode(command)) ?? self.command
    }
}

public enum OutboxKind: String, Sendable { case write, tap, photo }

/// Single row: store-wide revision, last sync time and the snapshot meta.
@Model
public final class SyncMetaRecord {
    public var rev: Int?
    public var lastSync: Date?
    public var meta: Data?
    public var apiInfo: Data?
    /// Who this cache belongs to: "<server URL>|<HA user id>". Records from any
    /// other account (or none, like 1.0's sample data) are wiped.
    public var accountKey: String?
    public var userName: String?
    /// Cache layout version; below `CacheSchema.format` the cache is rebuilt.
    public var format: Int?

    public init() {}
}

public enum CacheSchema {
    public static let models: [any PersistentModel.Type] = [CachedRecord.self, OutboxEntry.self, SyncMetaRecord.self]

    /// The SwiftData store, in the App Group container when available so the
    /// widget and intents can share it.
    /// Bumped when the cache must be rebuilt on update. 2 = keyed by account (build after 1.0).
    public static let format = 2

    /// For SwiftUI previews and UI tests: memory only, never the device store or the App Group.
    public static func previewContainer() throws -> ModelContainer {
        try container(appGroup: nil, inMemory: true)
    }

    public static func container(appGroup: String?, inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else if let appGroup, FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil {
            configuration = ModelConfiguration(schema: schema, groupContainer: .identifier(appGroup))
        } else {
            configuration = ModelConfiguration(schema: schema)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
