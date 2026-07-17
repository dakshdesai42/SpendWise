import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MerchantIdentityResolverTests {
    @Test
    func brandAliasesShareStableIdentity() {
        let misspelled = MerchantIdentityResolver.identity(forMerchant: "starbuck")
        let canonical = MerchantIdentityResolver.identity(forMerchant: "Starbucks")

        #expect(misspelled?.id == canonical?.id)
        #expect(misspelled?.displayName == "Starbucks")
        #expect(misspelled?.domain == "starbucks.com")
        #expect(misspelled?.suggestedCategory == "food")
        #expect(misspelled?.source == .canonicalCorrection)
    }

    @Test
    func statementNoiseResolvesToBrandIdentity() {
        let noisy = MerchantIdentityResolver.identity(
            fromRawNote: "POS DEBIT UBER *TRIP HELP.UBER.COM 4582",
            category: "transport"
        )
        let canonical = MerchantIdentityResolver.identity(forMerchant: "Uber")

        #expect(noisy.id == canonical?.id)
        #expect(noisy.displayName == "Uber")
        #expect(noisy.domain == "uber.com")
    }

    @Test
    func localMerchantsUseDiacriticInsensitiveStableKeys() {
        let first = MerchantIdentityResolver.identity(forMerchant: "Campus Café #123")
        let second = MerchantIdentityResolver.identity(forMerchant: "campus cafe")

        #expect(first?.id == second?.id)
        #expect(first?.displayName == "Campus Café")
        #expect(first?.domain == nil)
    }

    @Test
    func unknownMerchantsDoNotInventLogos() {
        let identity = MerchantIdentityResolver.identity(forMerchant: "Sharma General Store")

        #expect(identity?.id == "merchant:sharma general store")
        #expect(identity?.domain == nil)
        #expect(identity?.logoURL == nil)
        #expect(identity?.source == .userEntered)
    }
}
