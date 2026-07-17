import Foundation
import Testing
@testable import SpendWiseNativeCore

struct WalletCategoryMapperTests {
    @Test
    func mapsCommonMCCsToSpendWiseCategories() {
        #expect(WalletCategoryMapper.categoryKey(forMCC: 5411) == "food")        // grocery
        #expect(WalletCategoryMapper.categoryKey(forMCC: 5812) == "food")        // restaurant
        #expect(WalletCategoryMapper.categoryKey(forMCC: 4121) == "transport")   // taxi
        #expect(WalletCategoryMapper.categoryKey(forMCC: 5541) == "transport")   // fuel
        #expect(WalletCategoryMapper.categoryKey(forMCC: 3057) == "transport")   // airline
        #expect(WalletCategoryMapper.categoryKey(forMCC: 5816) == "subscription") // digital goods
        #expect(WalletCategoryMapper.categoryKey(forMCC: 5651) == "shopping")    // clothing
        #expect(WalletCategoryMapper.categoryKey(forMCC: 7832) == "entertainment") // cinema
        #expect(WalletCategoryMapper.categoryKey(forMCC: 8220) == "education")   // university
        #expect(WalletCategoryMapper.categoryKey(forMCC: 8011) == "health")      // doctors
        #expect(WalletCategoryMapper.categoryKey(forMCC: 6513) == "rent")        // real estate rental
    }

    @Test
    func unknownOrMissingMCCFallsBackToOther() {
        #expect(WalletCategoryMapper.categoryKey(forMCC: nil) == "other")
        #expect(WalletCategoryMapper.categoryKey(forMCC: 9999) == "other")
        #expect(WalletCategoryMapper.categoryKey(forMCC: 0) == "other")
    }

    @Test
    func refundsAndDepositsIgnoreMCC() {
        let refund = WalletTransaction(
            id: "t1", merchant: "Amazon", rawDescription: "AMZN REFUND",
            amount: 25, currencyCode: "USD", date: Date(),
            merchantCategoryCode: 5999, kind: .refund
        )
        let deposit = WalletTransaction(
            id: "t2", merchant: "Apple Cash", rawDescription: "TRANSFER",
            amount: 50, currencyCode: "USD", date: Date(),
            merchantCategoryCode: nil, kind: .deposit
        )
        #expect(WalletCategoryMapper.categoryKey(for: refund) == "refund")
        #expect(WalletCategoryMapper.categoryKey(for: deposit) == "other")
    }

    @Test
    func candidateSuggestsExpenseForPurchaseAndIncomeForRefund() {
        let purchase = WalletImportCandidate(transaction: WalletTransaction(
            id: "t3", merchant: "Starbucks", rawDescription: "STARBUCKS #123",
            amount: 6.5, currencyCode: "USD", date: Date(),
            merchantCategoryCode: 5814, kind: .purchase
        ))
        #expect(purchase.suggestedType == .expense)
        #expect(purchase.suggestedCategory == "food")

        let refund = WalletImportCandidate(transaction: WalletTransaction(
            id: "t4", merchant: "Amazon", rawDescription: "AMZN REFUND",
            amount: 25, currencyCode: "USD", date: Date(),
            merchantCategoryCode: 5999, kind: .refund
        ))
        #expect(refund.suggestedType == .income)
    }

    @Test
    func draftCarriesAmountCurrencyDateAndCategoryOverride() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let candidate = WalletImportCandidate(transaction: WalletTransaction(
            id: "t5", merchant: "Uber", rawDescription: "UBER *TRIP",
            amount: 18.4, currencyCode: "USD", date: date,
            merchantCategoryCode: 4121, kind: .purchase
        ))

        let draft = candidate.draft()
        #expect(draft.amount == 18.4)
        #expect(draft.currency == "USD")
        #expect(draft.date == date)
        #expect(draft.category == "transport")
        #expect(draft.type == .expense)

        let overridden = candidate.draft(categoryOverride: "food")
        #expect(overridden.category == "food")
    }
}
