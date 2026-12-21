import Foundation
import LaundryAPI

/// 1.11 (15): a cancelled purchase review's choices, one per card, kept on this
/// iPhone until that item is added. Nothing is sent to Home Assistant.
enum ReviewDrafts {
    private static func key(_ cardID: String) -> String { "reviewDraft.\(cardID)" }

    static func load(_ cardID: String) -> ReviewDraft? {
        guard let data = UserDefaults.standard.data(forKey: key(cardID)) else { return nil }
        return try? JSONDecoder().decode(ReviewDraft.self, from: data)
    }

    static func save(_ draft: ReviewDraft) {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: key(draft.cardID))
    }

    static func remove(_ cardID: String) {
        UserDefaults.standard.removeObject(forKey: key(cardID))
    }

    /// Sign-out and data resets: every card's draft goes with the account's cache.
    static func removeAll() {
        let defaults = UserDefaults.standard
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix("reviewDraft.") {
            defaults.removeObject(forKey: name)
        }
    }
}
