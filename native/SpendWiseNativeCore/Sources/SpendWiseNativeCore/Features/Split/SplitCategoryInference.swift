import Foundation

// MARK: - SplitCategoryInference
//
// Split expenses don't store a category (schema shared with the web app),
// but their descriptions usually say what they were: "Dinner at Dominos",
// "Goa cab", "March rent". This infers a SpendWise category key so split
// rows can wear the right icon — brand catalog first, keywords second,
// "other" only when the words say nothing.

public enum SplitCategoryInference {

    public static func categoryKey(for description: String) -> String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "other" }

        // A recognized brand knows its own aisle (Dominos → food,
        // Uber → transport, Netflix → subscription…).
        if let brand = MerchantLogoCatalog.suggestedCategory(for: trimmed) {
            return brand
        }

        let words = trimmed
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()

        for (key, needles) in Self.keywordTable {
            if needles.contains(where: { words.contains($0) }) {
                return key
            }
        }
        return "other"
    }

    /// Order matters: earlier entries win when a description matches two
    /// (e.g. "dinner on the train" reads as food, not transport).
    private static let keywordTable: [(String, [String])] = [
        ("food", [
            "dinner", "lunch", "breakfast", "brunch", "snack", "pizza", "burger",
            "biryani", "chai", "coffee", "cafe", "restaurant", "food", "drinks",
            "beer", "bar ", "groceries", "grocery", "swiggy", "zomato", "dhaba",
            "thali", "momo", "dessert", "ice cream"
        ]),
        ("transport", [
            "uber", "ola", "cab", "taxi", "auto", "rickshaw", "fuel", "petrol",
            "diesel", "flight", "train", "bus", "metro", "toll", "parking", "ride"
        ]),
        ("rent", [
            "rent", "deposit", "lease", "maintenance", "electricity", "water bill",
            "wifi", "internet", "utilities", "gas bill"
        ]),
        ("entertainment", [
            "movie", "cinema", "concert", "tickets", "game", "bowling", "club",
            "party", "netflix party", "show", "match", "trip", "hotel", "resort",
            "airbnb", "vacation", "goa"
        ]),
        ("shopping", [
            "shopping", "clothes", "shoes", "gift", "amazon order", "mall",
            "furniture", "decor"
        ]),
        ("health", [
            "medicine", "pharmacy", "doctor", "hospital", "gym", "clinic", "dental"
        ]),
        ("subscription", [
            "subscription", "membership", "renewal", "plan "
        ]),
        ("education", [
            "course", "books", "tuition", "class", "exam", "workshop"
        ])
    ]
}
