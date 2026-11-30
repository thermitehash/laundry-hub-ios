import Foundation
@testable import HAClient
import Testing

/// The 1.5 sign-out bug: an update must never be taken for a reinstall.
@Suite("Install check")
struct InstallCheckTests {
    /// A folder under a name with a space, like the real "Application Support".
    func tempDir(_ name: String, create: Bool) throws -> URL {
        let base = FileManager.default.temporaryDirectory.appending(path: "Application Support \(UUID().uuidString)")
        let url = base.appending(path: name)
        if create { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    @Test func updateFromBeforeTheMarkerKeepsTheSignIn() throws {
        let diagnostics = try tempDir("Diagnostics", create: true)
        #expect(diagnostics.path().contains("%20"), "the encoding that broke 1.5")
        #expect(!InstallCheck.isFreshInstall(markerPresent: false, priorState: [diagnostics]),
                "a 1.4 install has the folder: an update, not a reinstall")
    }

    @Test func markerAloneMeansAnUpdate() throws {
        let missing = try tempDir("Diagnostics", create: false)
        #expect(!InstallCheck.isFreshInstall(markerPresent: true, priorState: [missing]))
    }

    @Test func anyPriorStateCounts() throws {
        let missing = try tempDir("Diagnostics", create: false)
        let photos = try tempDir("Photos", create: true)
        #expect(!InstallCheck.isFreshInstall(markerPresent: false, priorState: [missing, photos]))
    }

    @Test func nothingLeftMeansAFreshInstall() throws {
        let missing = try tempDir("Diagnostics", create: false)
        #expect(InstallCheck.isFreshInstall(markerPresent: false, priorState: [missing]))
    }
}
