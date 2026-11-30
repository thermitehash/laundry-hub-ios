import Foundation

/// Keychain items survive app deletion, so the first launch after a reinstall clears the
/// saved sign-in (1.5). That needs telling a fresh install from an update, which keeps it.
///
/// An update has either the install marker (1.5+) or something an earlier launch left in the
/// app's own containers (deleted with the app). 1.5 (7)/(8) checked one folder with
/// `URL.path()`, which percent-encodes "Application Support" as "Application%20Support", so
/// it never matched: every 1.4 → 1.5 update was taken for a reinstall and signed out.
public enum InstallCheck {
    /// True only when there's no marker and none of `priorState` exists.
    public static func isFreshInstall(markerPresent: Bool, priorState: [URL],
                                      fileManager: FileManager = .default) -> Bool {
        guard !markerPresent else { return false }
        return !priorState.contains { fileManager.fileExists(atPath: $0.path(percentEncoded: false)) }
    }
}
