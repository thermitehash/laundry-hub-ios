import Foundation

/// Home Assistant timestamps: ISO 8601 with an offset and up to 6 fractional
/// digits (`2026-11-27T20:13:00.123456+00:00`), or plain dates (`2026-11-27`).
public enum HADate {
    private static let fraction = try! NSRegularExpression(pattern: #"\.(\d{1,9})"#)

    public static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        var value = text
        // Normalise the fraction to 3 digits so ISO8601DateFormatter accepts it.
        if let match = fraction.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
           let range = Range(match.range(at: 1), in: value)
        {
            let digits = String(value[range].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            value.replaceSubrange(range, with: digits)
        }
        if value.hasSuffix("Z") == false, value.count == 19, value.contains("T") {
            value += "Z"  // naive timestamps are UTC on the server
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withFullDate]
        return formatter.date(from: value)
    }

    /// Server-style timestamp for values the app writes locally.
    public static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
