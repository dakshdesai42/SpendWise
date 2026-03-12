import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MerchantNormalizerTests {
    @Test
    func canonicalizesImportedMerchantNoise() {
        let display = MerchantNormalizer.normalizedDisplayName(
            from: "POS DEBIT UBER *TRIP HELP.UBER.COM 4582",
            category: "transport"
        )

        #expect(display == "Uber")
    }

    @Test
    func fallsBackToCategoryLabelWhenNoteIsEmpty() {
        let expense = Expense(
            id: "e1",
            userId: "u1",
            note: "",
            category: "food",
            amount: 12.5,
            currency: "USD",
            date: Date(),
            type: .expense
        )

        #expect(expense.cleanedMerchantName == "Food")
    }
}
