import Foundation
import os

/// The app's diagnostics: every line goes to OSLog (subsystem
/// `com.thermitehash.laundryhub`) and to a small rotating file in the app
/// container, written synchronously so the last lines before a crash survive.
/// Never log tokens, passwords or photo URLs (they carry signatures).
public final class Diagnostics: @unchecked Sendable {
    public static let shared = Diagnostics()

    public enum Level: String, Sendable { case info, warning, error }

    private let lock = NSLock()
    private var directory: URL?
    /// Each file holds up to this much; one older file is kept.
    public var maxFileSize = 256 * 1024
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public init() {}

    /// Call once at launch with a directory inside the app's container.
    public func configure(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        lock.withLock { self.directory = directory }
    }

    public var currentFile: URL? { lock.withLock { directory?.appending(path: "diagnostics.log") } }
    private var previousFile: URL? { directory?.appending(path: "diagnostics.1.log") }

    public func log(_ category: String, _ message: String, level: Level = .info) {
        let logger = Logger(subsystem: "com.thermitehash.laundryhub", category: category)
        switch level {
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
        lock.withLock {
            guard let directory else { return }
            let file = directory.appending(path: "diagnostics.log")
            let line = "\(formatter.string(from: .now)) [\(level.rawValue)] [\(category)] \(message)\n"
            rotateIfNeeded(file)
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: file, options: .atomic)
            }
        }
    }

    private func rotateIfNeeded(_ file: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path())[.size] as? Int) ?? 0
        guard size > maxFileSize, let previous = previousFile else { return }
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: file, to: previous)
    }

    /// Both files, oldest first.
    public func contents() -> String {
        lock.withLock {
            [previousFile, directory?.appending(path: "diagnostics.log")]
                .compactMap { $0 }
                .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
                .joined()
        }
    }

    /// A shareable report: a header the app supplies, then the log.
    public func export(header: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "LaundryHub-diagnostics.txt")
        try Data((header + "\n\n" + contents()).utf8).write(to: url, options: .atomic)
        return url
    }

    public func clear() {
        lock.withLock {
            for file in [previousFile, directory?.appending(path: "diagnostics.log")].compactMap({ $0 }) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

/// Shorthand: `diag("sync", "reset from rev 412")`.
public func diag(_ category: String, _ message: String, level: Diagnostics.Level = .info) {
    Diagnostics.shared.log(category, message, level: level)
}
