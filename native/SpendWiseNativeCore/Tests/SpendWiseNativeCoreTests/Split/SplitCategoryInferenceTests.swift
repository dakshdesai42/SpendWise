import Testing
@testable import SpendWiseNativeCore

@Suite("Split category inference")
struct SplitCategoryInferenceTests {
    @Test("Keywords map to the right aisle")
    func keywords() {
        #expect(SplitCategoryInference.categoryKey(for: "Dinner at the dhaba") == "food")
        #expect(SplitCategoryInference.categoryKey(for: "March rent") == "rent")
        #expect(SplitCategoryInference.categoryKey(for: "Goa cab") == "transport")
        #expect(SplitCategoryInference.categoryKey(for: "Movie tickets") == "entertainment")
        #expect(SplitCategoryInference.categoryKey(for: "Pharmacy run") == "health")
    }

    @Test("Earlier table entries win ties")
    func tieBreaks() {
        // "dinner" (food) appears before "train" (transport) in priority.
        #expect(SplitCategoryInference.categoryKey(for: "Dinner on the train") == "food")
    }

    @Test("Unknown descriptions fall back to other")
    func fallback() {
        #expect(SplitCategoryInference.categoryKey(for: "Misc stuff") == "other")
        #expect(SplitCategoryInference.categoryKey(for: "") == "other")
    }
}
