import FakeHA
import Foundation
import LaundryAPI
import Testing
@testable import Store

@Suite("Photos")
struct PhotoTests {
    @Test func resizesToLongEdge() throws {
        let big = try #require(DemoData.swatch(colors: ["red"], pattern: "plaid", seed: 2, size: 2400))
        let jpeg = try #require(PhotoProcessor.jpeg(from: big))
        let size = try #require(PhotoProcessor.pixelSize(jpeg))
        #expect(max(size.width, size.height) == 1600)
        let small = try #require(DemoData.swatch(colors: ["red"], pattern: "solid", seed: 2, size: 300))
        let smallJPEG = try #require(PhotoProcessor.jpeg(from: small))
        let kept = try #require(PhotoProcessor.pixelSize(smallJPEG))
        #expect(kept.width == 300)
    }

    @Test func lruEvictsOldestBeyondCap() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)")
        let blob = Data(repeating: 7, count: 400)
        let cache = PhotoCache(directory: dir, cap: 1000, download: { _ in blob }, resign: { _, _, _ in "" })
        for i in 0..<4 {
            _ = await cache.thumbnail(garmentID: "g", photo: PhotoURL(name: "p\(i).jpg", full: "/f\(i)", thumb: "/t\(i)"))
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await cache.diskUsage <= 1000)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(left == ["p2.jpg.thumb", "p3.jpg.thumb"])
    }

    @Test func expiredURLIsResigned() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)")
        let cache = PhotoCache(directory: dir, download: { path in
            guard path == "/fresh" else { throw URLError(.userAuthenticationRequired) }
            return Data([1, 2, 3])
        }, resign: { _, name, size in
            #expect(name == "a.jpg" && size == .thumb)
            return "/fresh"
        })
        let data = await cache.thumbnail(garmentID: "g", photo: PhotoURL(name: "a.jpg", full: "/old", thumb: "/old"))
        #expect(data == Data([1, 2, 3]))
    }
}
