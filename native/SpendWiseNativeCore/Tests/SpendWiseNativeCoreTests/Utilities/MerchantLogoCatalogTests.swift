import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MerchantLogoCatalogTests {
    @Test
    func exactBrandNamesResolve() {
        #expect(MerchantLogoCatalog.domain(for: "Uber") == "uber.com")
        #expect(MerchantLogoCatalog.domain(for: "Netflix") == "netflix.com")
        #expect(MerchantLogoCatalog.domain(for: "Swiggy") == "swiggy.com")
    }

    @Test
    func longestContainedTokenWins() {
        // "uber eats" must beat the shorter "uber" matcher.
        #expect(MerchantLogoCatalog.domain(for: "Uber Eats Mumbai") == "ubereats.com")
        #expect(MerchantLogoCatalog.domain(for: "Uber Trip Help") == "uber.com")
    }

    @Test
    func matchingIsCaseAndWhitespaceInsensitive() {
        #expect(MerchantLogoCatalog.domain(for: "  STARBUCKS  ") == "starbucks.com")
        #expect(MerchantLogoCatalog.domain(for: "mcdonald's") == "mcdonalds.com")
    }

    @Test
    func canonicalDisplayNamesCorrectMisspellingsAndShortAliases() {
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "starbuck") == "Starbucks")
        #expect(MerchantLogoCatalog.correctedDisplayName(for: "starbuck") == "Starbucks")
        #expect(MerchantLogoCatalog.domain(for: "mcd") == "mcdonalds.com")
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "mcd") == "McDonald's")
        #expect(MerchantLogoCatalog.correctedDisplayName(for: "mcd") == "McDonald's")
    }

    @Test
    func unknownMerchantsReturnNilNotGuesses() {
        #expect(MerchantLogoCatalog.domain(for: "Sharma General Store") == nil)
        #expect(MerchantLogoCatalog.domain(for: "") == nil)
    }

    @Test
    func wordBoundaryPreventsSubstringFalsePositives() {
        // "ola" inside "Granola", "apple" inside "Pineapple", "target" inside
        // "Targetting" must NOT match.
        #expect(MerchantLogoCatalog.domain(for: "Granola Bar Shop") == nil)
        #expect(MerchantLogoCatalog.domain(for: "Pineapple Stand") == nil)
        #expect(MerchantLogoCatalog.domain(for: "Ola") == "olacabs.com")
        #expect(MerchantLogoCatalog.domain(for: "Apple Store") == "apple.com")
    }

    @Test
    func genericWordBrandsOnlyMatchAtStart() {
        // Statement strings lead with the brand ("WISE US INC"); incidental
        // English uses bury the word mid-name.
        #expect(MerchantLogoCatalog.domain(for: "Wise PLC") == "wise.com")
        #expect(MerchantLogoCatalog.domain(for: "Discover E-Payment") == "discover.com")
        #expect(MerchantLogoCatalog.domain(for: "Chase Sapphire") == "chase.com")
        #expect(MerchantLogoCatalog.domain(for: "My Wise Friend Cafe") == nil)
        #expect(MerchantLogoCatalog.domain(for: "Sea Shell Cafe") == nil)
        #expect(MerchantLogoCatalog.domain(for: "Chasewood Apartments") == nil)
    }

    @Test
    func studentEssentialsResolve() {
        #expect(MerchantLogoCatalog.domain(for: "QDOBA 0123") == "qdoba.com")
        #expect(MerchantLogoCatalog.domain(for: "Patel Brothers Edison") == "patelbros.com")
        #expect(MerchantLogoCatalog.domain(for: "Western Union T4U") == "westernunion.com")
        #expect(MerchantLogoCatalog.domain(for: "T-Mobile*Auto Pay") == "t-mobile.com")
        #expect(MerchantLogoCatalog.domain(for: "AT&T Payment") == "att.com")
        #expect(MerchantLogoCatalog.domain(for: "Chick-fil-A #4567") == "chick-fil-a.com")
        #expect(MerchantLogoCatalog.domain(for: "Dave & Buster's") == "daveandbusters.com")
        #expect(MerchantLogoCatalog.domain(for: "H-E-B #588") == "heb.com")
    }

    @Test
    func indiaAndUSBrandExpansionResolve() {
        #expect(MerchantLogoCatalog.domain(for: "AMUL STORE AHMEDABAD") == "amul.com")
        #expect(MerchantLogoCatalog.domain(for: "Mother Dairy Booth") == "motherdairy.com")
        #expect(MerchantLogoCatalog.domain(for: "Zudio Phoenix Mall") == "zudio.com")
        #expect(MerchantLogoCatalog.domain(for: "Tata Play Recharge") == "tataplay.com")
        #expect(MerchantLogoCatalog.domain(for: "Policybazaar Insurance") == "policybazaar.com")
        #expect(MerchantLogoCatalog.domain(for: "Birkenstock Boston") == "birkenstock.com")
        #expect(MerchantLogoCatalog.domain(for: "Blue Bottle Coffee") == "bluebottlecoffee.com")
        #expect(MerchantLogoCatalog.domain(for: "FreshDirect Grocery") == "freshdirect.com")
        #expect(MerchantLogoCatalog.domain(for: "Fandango Tickets") == "fandango.com")
        #expect(MerchantLogoCatalog.domain(for: "HOKA Running") == "hoka.com")
    }

    @Test
    func expandedBrandsSuggestUsefulCategories() {
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Amul") == "food")
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Birkenstock") == "shopping")
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Blue Bottle") == "food")
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Tata Play") == "utilities")
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Fandango") == "entertainment")
        #expect(MerchantLogoCatalog.suggestedCategory(for: "Hims") == "health")
    }

    @Test
    func expandedCanonicalNamesStayClean() {
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "amul") == "Amul")
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "hoka") == "HOKA")
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "bsnl") == "BSNL")
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "d2h") == "D2H")
        #expect(MerchantLogoCatalog.canonicalDisplayName(for: "pf chang") == "P.F. Chang's")
    }

    @Test
    func logoURLOnlyExistsForKnownBrands() {
        // Icons now route through SpendWise's own backend rather than being
        // fetched from Google by each device — the per-user IP leak that
        // indirection exists to close. The catalog therefore needs a proxy
        // before it will hand out any URL at all.
        MerchantLogoCatalog.configureIconProxy(
            baseURL: URL(string: "https://api.example.test/api")!
        )
        defer { MerchantLogoCatalog.configureIconProxy(baseURL: nil) }

        let known = MerchantLogoCatalog.logoURL(for: "Spotify")
        #expect(known?.absoluteString.contains("spotify.com") == true)
        #expect(known?.host == "api.example.test")
        #expect(known?.path == "/api/icons")
        #expect(MerchantLogoCatalog.logoURL(for: "Corner Chai Stall") == nil)

        // Fails CLOSED: with no proxy configured the app shows category
        // icons rather than falling back to calling the icon provider
        // directly, which is exactly what this indirection removed.
        //
        // Asserted HERE rather than as its own test: `iconProxyBaseURL` is a
        // process-global, and a separate test asserting it is nil would race
        // every concurrently-running test that configures it.
        MerchantLogoCatalog.configureIconProxy(baseURL: nil)
        #expect(MerchantLogoCatalog.logoURL(for: "Spotify") == nil)
    }
}
