import CoreGraphics
import Foundation
import HAClient
import ImageIO
import LaundryAPI
import UniformTypeIdentifiers

/// The same pipeline the server runs (photos.process_image): apply the EXIF
/// orientation, drop metadata, and save a 1600 px long-edge JPEG. Doing it on
/// the phone converts HEIC (which the server can't read) and keeps uploads small.
public enum PhotoProcessor {
    public static let longEdge = 1600
    public static let quality = 0.85

    public static func jpeg(from data: Data, longEdge: Int = longEdge) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,  // EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        // No metadata dictionary: EXIF/GPS are not copied.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    public static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (w, h)
    }
}

/// JPEGs waiting in the outbox (deleted once uploaded, or on sign-out).
public struct OutboxPhotoStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func save(_ jpeg: Data) throws -> String {
        let name = "\(UUID().uuidString).jpg"
        try jpeg.write(to: directory.appending(path: name), options: .atomic)
        return name
    }

    public func url(_ name: String) -> URL { directory.appending(path: name) }
    public func data(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }
    public func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
    public func removeAll() { try? FileManager.default.removeItem(at: directory) }
}

/// Thumbnails cached on disk with an LRU cap (200 MB); full-size photos load
/// on demand and live only in memory. Expired signed URLs are re-signed with
/// `photo/url`.
public actor PhotoCache {
    public static let defaultCap = 200 * 1024 * 1024
    private let directory: URL
    private let cap: Int
    private let memory = NSCache<NSString, NSData>()
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private var download: @Sendable (String) async throws -> Data
    private var resign: @Sendable (String, String, PhotoSize) async throws -> String

    public init(directory: URL, cap: Int = defaultCap,
                download: @escaping @Sendable (String) async throws -> Data,
                resign: @escaping @Sendable (_ garmentID: String, _ filename: String, PhotoSize) async throws -> String) {
        self.directory = directory
        self.cap = cap
        self.download = download
        self.resign = resign
        memory.totalCostLimit = 60 * 1024 * 1024
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Thumbnail of one photo (disk cache, then network).
    public func thumbnail(garmentID: String, photo: PhotoURL) async -> Data? {
        await image(garmentID: garmentID, photo: photo, size: .thumb)
    }

    /// Full-size photo (memory only).
    public func full(garmentID: String, photo: PhotoURL) async -> Data? {
        await image(garmentID: garmentID, photo: photo, size: .full)
    }

    private func image(garmentID: String, photo: PhotoURL, size: PhotoSize) async -> Data? {
        let key = "\(photo.name).\(size.rawValue)"
        if let cached = memory.object(forKey: key as NSString) { return cached as Data }
        let path = size == .full ? photo.full : photo.thumb
        if let url = URL(string: path), url.isFileURL {  // queued upload
            return try? Data(contentsOf: url)
        }
        if size == .thumb, let data = readDisk(key) {
            memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
            return data
        }
        if let running = inFlight[key] { return await running.value }
        let download = download
        let resign = resign
        let task = Task<Data?, Never> {
            if let data = try? await download(path) { return data }
            // Signed URLs expire after 24 h: ask for a fresh one and retry.
            guard let fresh = try? await resign(garmentID, photo.name, size) else { return nil }
            return try? await download(fresh)
        }
        inFlight[key] = task
        let data = await task.value
        inFlight[key] = nil
        if let data {
            memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
            if size == .thumb { writeDisk(key, data) }
        }
        return data
    }

    private func file(_ key: String) -> URL {
        directory.appending(path: key.replacingOccurrences(of: "/", with: "_"))
    }

    private func readDisk(_ key: String) -> Data? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path)  // LRU touch
        return data
    }

    private func writeDisk(_ key: String, _ data: Data) {
        try? data.write(to: file(key), options: .atomic)
        evict()
    }

    /// Remove least-recently-used files until the cache is under the cap.
    public func evict() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
        else { return }
        var entries = files.compactMap { url -> (URL, Date, Int)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        guard total > cap else { return }
        entries.sort { $0.1 < $1.1 }
        for (url, _, size) in entries where total > cap {
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }

    public var diskUsage: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    public func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
