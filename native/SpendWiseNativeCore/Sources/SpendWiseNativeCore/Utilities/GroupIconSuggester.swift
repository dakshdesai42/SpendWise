import Foundation

// MARK: - GroupIconSuggester
//
// Infers a fitting icon from a group's NAME so a group looks rich the moment
// it's created — no manual step. Two layers:
//   1. Keyword → emoji (offline, deterministic): "Goa Trip" → ✈️, "Apt 4B" → 🏠.
//   2. Brand logo from the internet: a group named after a brand ("Netflix
//      crew") reuses the merchant logo catalog's favicon URL.
// A user-set emoji or uploaded photo always wins over these suggestions.

public enum GroupIconSuggester {
    /// Most specific keywords first so "beach trip" → 🏖️ rather than ✈️.
    private static let rules: [(keywords: [String], emoji: String)] = [
        (["beach", "bali", "island", "goa", "maldives", "coast", "seaside"], "🏖️"),
        (["ski", "snow", "alps", "winter"], "⛷️"),
        (["camp", "trek", "hike", "mountain", "trail", "outdoor"], "🏕️"),
        (["trip", "travel", "vacation", "holiday", "tour", "getaway", "roadtrip", "euro", "backpack"], "✈️"),
        (["apartment", "apt", "flat", "house", "home", "roommate", "roomie", "rent", "household", "villa", "hostel", "dorm", "lease"], "🏠"),
        (["office", "work", "team", "colleague", "coworker", "startup", "company", "client"], "💼"),
        (["wedding", "marriage", "shaadi", "engagement", "honeymoon"], "💍"),
        (["birthday", "party", "celebration", "bash", "anniversary"], "🎉"),
        (["family", "fam", "parents", "siblings", "cousins"], "👨‍👩‍👧‍👦"),
        (["coffee", "cafe", "café"], "☕️"),
        (["dinner", "lunch", "brunch", "food", "restaurant", "foodie", "eats", "kitchen", "groceries", "grocery"], "🍽️"),
        (["bar", "drinks", "beer", "pub", "night out", "nightout"], "🍻"),
        (["movie", "cinema", "film", "netflix", "show"], "🎬"),
        (["concert", "music", "gig", "festival", "fest"], "🎫"),
        (["gym", "fitness", "sports", "football", "cricket", "soccer", "match", "game", "run"], "🏋️"),
        (["car", "road", "fuel", "petrol", "cab", "ride", "uber"], "🚗"),
        (["college", "school", "class", "university", "uni", "study", "exam"], "🎓"),
        (["diwali", "christmas", "newyear", "new year", "holi", "eid", "thanksgiving"], "🎊"),
        (["gift", "secret santa", "santa"], "🎁"),
    ]

    /// A keyword-matched emoji for the name, or nil if nothing fits.
    public static func suggestedEmoji(for name: String) -> String? {
        let lower = name
            .folding(options: .diacriticInsensitive, locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return nil }
        for rule in rules where rule.keywords.contains(where: { lower.contains($0) }) {
            return rule.emoji
        }
        return nil
    }

    /// A brand logo URL when the name resembles a known merchant (e.g. a group
    /// named "Netflix" or "Starbucks"), reusing the app's merchant logo catalog.
    public static func suggestedLogoURL(for name: String, size: Int = 128) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return MerchantLogoCatalog.logoURL(for: trimmed, size: size)
    }
}
