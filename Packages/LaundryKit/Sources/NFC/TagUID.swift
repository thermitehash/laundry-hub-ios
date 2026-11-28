import Foundation

/// Tag UIDs in the exact form the tap stations send and the server stores:
/// upper-case hex, no separators, 4, 7 or 10 bytes (ISO 14443A).
///
/// Matches `models.normalize_uid` on the server and the station firmware
/// (`packages/tap-station.yaml` keeps hex digits and upper-cases them).
public enum TagUID {
    public static let validByteCounts: Set<Int> = [4, 7, 10]

    /// UID from the bytes Core NFC reports (`NFCMiFareTag.identifier`).
    public static func format(_ bytes: Data) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// Normalise typed or pasted input (`04:a1:b2…`, `04-A1-B2…`, spaces).
    /// Returns nil when it isn't a valid 4/7/10-byte UID.
    public static func normalize(_ raw: String) -> String? {
        let cleaned = raw.unicodeScalars.filter { !CharacterSet(charactersIn: " \t\n:-").contains($0) }
        let upper = String(String.UnicodeScalarView(cleaned)).uppercased()
        guard !upper.isEmpty, upper.allSatisfy(\.isHexDigit), upper.count.isMultiple(of: 2),
              validByteCounts.contains(upper.count / 2)
        else { return nil }
        return upper
    }

    /// Groups of two for display (`04 A1 B2 …`).
    public static func display(_ uid: String) -> String {
        stride(from: 0, to: uid.count, by: 2).map { offset -> String in
            let start = uid.index(uid.startIndex, offsetBy: offset)
            let end = uid.index(start, offsetBy: 2, limitedBy: uid.endIndex) ?? uid.endIndex
            return String(uid[start..<end])
        }.joined(separator: " ")
    }
}
