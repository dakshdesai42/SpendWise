import Foundation
import Testing
@testable import SpendWiseNativeCore

// NOTE ON MERCHANT NAMES.
//
// Several tests below assert that the learner stays SILENT. They used to do
// that with real brands — Starbucks, Uber, Vodafone — which stopped working
// when the learner gained a brand catalogue and seed lexicon that answer for
// well-known merchants at confidence 0.72 with no user history at all. That
// is deliberate behaviour (covered by `brandSeedAnswersWithoutHistory`), so
// these tests now use an invented merchant the catalogue cannot know. That
// keeps them testing what they were written to test — the LEARNED model —
// rather than accidentally testing the seed.
private let unknownBrand = "Qthara Vexil"

struct MerchantCategoryLearnerTests {
    private func makeLearner(
        minimumExamplesForBayes: Int = 5,
        confidenceThreshold: Double = 0.55
    ) -> (MerchantCategoryLearner, UserDefaults) {
        let suiteName = "test.learner.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let learner = MerchantCategoryLearner(
            defaults: defaults,
            minimumExamplesForBayes: minimumExamplesForBayes,
            confidenceThreshold: confidenceThreshold
        )
        return (learner, defaults)
    }

    // MARK: Exact-merchant memory

    @Test
    func exactMerchantIsRememberedImmediately() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "Starbucks", categoryKey: "food", userId: "u1")

        let suggestion = learner.suggestion(for: "Starbucks", userId: "u1")
        #expect(suggestion?.categoryKey == "food")
        #expect(suggestion?.confidence == 0.95)
    }

    @Test
    func exactMatchIsCaseAndPunctuationInsensitive() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "STARBUCKS!!", categoryKey: "food", userId: "u1")

        #expect(learner.suggestion(for: "starbucks", userId: "u1")?.categoryKey == "food")
    }

    @Test
    func correctionOverwritesPreviousMapping() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "Amazon", categoryKey: "shopping", userId: "u1")
        learner.recordExample(merchant: "Amazon", categoryKey: "entertainment", userId: "u1")

        #expect(learner.suggestion(for: "Amazon", userId: "u1")?.categoryKey == "entertainment")
    }

    // MARK: Token generalization (Bayes layer)

    @Test
    func generalizesAcrossMerchantVariants() {
        let (learner, _) = makeLearner(minimumExamplesForBayes: 3)
        // Statement-style variants share the "starbucks" token.
        learner.recordExample(merchant: "STARBUCKS #4821", categoryKey: "food", userId: "u1")
        learner.recordExample(merchant: "Starbucks Coffee Mumbai", categoryKey: "food", userId: "u1")
        learner.recordExample(merchant: "STARBUCKS STORE 99", categoryKey: "food", userId: "u1")

        // Unseen variant — exact match misses, Bayes catches the token.
        let suggestion = learner.suggestion(for: "Starbucks Airport Kiosk", userId: "u1")
        #expect(suggestion?.categoryKey == "food")
        #expect((suggestion?.confidence ?? 0) >= 0.55)
    }

    @Test
    func staysQuietBelowMinimumExamples() {
        let (learner, _) = makeLearner(minimumExamplesForBayes: 5)
        learner.recordExample(merchant: "\(unknownBrand) Prem", categoryKey: "transport", userId: "u1")
        learner.recordExample(merchant: "\(unknownBrand) Skoth", categoryKey: "food", userId: "u1")

        // Not an exact match and below the Bayes floor → no suggestion.
        #expect(learner.suggestion(for: "\(unknownBrand) Draneth", userId: "u1") == nil)
    }

    @Test
    func unknownVocabularyProducesNoSuggestion() {
        let (learner, _) = makeLearner(minimumExamplesForBayes: 1)
        for i in 0..<6 {
            learner.recordExample(merchant: "Starbucks \(i)", categoryKey: "food", userId: "u1")
        }

        // No shared tokens with training data → must not fall back to the
        // most common category.
        #expect(learner.suggestion(for: "Zdrimu Kolvane", userId: "u1") == nil)
    }

    // MARK: Signal hygiene

    @Test
    func otherCategoryIsNotLearned() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "Mystery Shop", categoryKey: "other", userId: "u1")

        #expect(learner.suggestion(for: "Mystery Shop", userId: "u1") == nil)
    }

    @Test
    func emptyMerchantOrUserIsIgnored() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "   ", categoryKey: "food", userId: "u1")
        learner.recordExample(merchant: unknownBrand, categoryKey: "food", userId: "")

        // Recorded under an empty user id, so u1 learned nothing.
        #expect(learner.suggestion(for: unknownBrand, userId: "u1") == nil)
        #expect(learner.suggestion(for: "", userId: "u1") == nil)
    }

    // MARK: Persistence & isolation

    @Test
    func modelPersistsAcrossInstances() {
        let (learner, defaults) = makeLearner()
        learner.recordExample(merchant: "Starbucks", categoryKey: "food", userId: "u1")

        let revived = MerchantCategoryLearner(defaults: defaults)
        #expect(revived.suggestion(for: "Starbucks", userId: "u1")?.categoryKey == "food")
    }

    @Test
    func usersAreIsolated() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: unknownBrand, categoryKey: "food", userId: "u1")

        // u1's history must not answer for u2. An invented merchant is used
        // so a non-nil result can only have come from u1's model.
        #expect(learner.suggestion(for: unknownBrand, userId: "u1")?.categoryKey == "food")
        #expect(learner.suggestion(for: unknownBrand, userId: "u2") == nil)
    }

    @Test
    func resetWipesTheModel() {
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: unknownBrand, categoryKey: "food", userId: "u1")
        learner.reset(userId: "u1")

        #expect(learner.suggestion(for: unknownBrand, userId: "u1") == nil)
    }

    /// The behaviour that superseded the five tests above: a well-known brand
    /// gets a category from the catalogue/seed lexicon with NO user history.
    /// Asserted explicitly so it is covered rather than merely assumed.
    @Test
    func brandSeedAnswersWithoutHistory() {
        let (learner, _) = makeLearner()
        let suggestion = learner.suggestion(for: "Starbucks", userId: "u1")
        #expect(suggestion?.categoryKey == "food")
        // Seed-derived confidence sits below what a learned exact match earns.
        #expect((suggestion?.confidence ?? 1) < 0.9)
    }

    // MARK: Tokenization

    @Test
    func tokenizerDropsNoiseAndNumbers() {
        let tokens = MerchantCategoryLearner.tokenize("POS DEBIT UBER *TRIP 4582 WWW.UBER.COM")
        #expect(tokens.contains("uber"))
        #expect(tokens.contains("trip"))
        #expect(!tokens.contains("pos"))
        #expect(!tokens.contains("debit"))
        #expect(!tokens.contains("4582"))
        #expect(!tokens.contains("www"))
    }
    // MARK: Multilingual seed lexicon

    @Test
    func hinglishWordsGetSuggestionsOnDayOne() {
        // Brand-new user, zero history — the seed lexicon should still know
        // the words SpendWise's users actually type.
        let (learner, _) = makeLearner()
        #expect(learner.suggestion(for: "chai", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "kirana store", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "bhada", userId: "u")?.categoryKey == "rent")
        #expect(learner.suggestion(for: "auto", userId: "u")?.categoryKey == "transport")
        #expect(learner.suggestion(for: "dawai", userId: "u")?.categoryKey == "health")
    }

    @Test
    func indianEverydayPhrasesGetSuggestionsOnDayOne() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "dinner", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "dinnner", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "office lunch", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "jamvanu", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "rotli shaak", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "ganne ka juice", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "nimbu pani", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "petrol", userId: "u")?.categoryKey == "transport")
        #expect(learner.suggestion(for: "bijli bill", userId: "u")?.categoryKey == "utilities")
        #expect(learner.suggestion(for: "college fees", userId: "u")?.categoryKey == "education")
    }

    @Test
    func phraseModelDisambiguatesSharedWords() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "movie ticket", userId: "u")?.categoryKey == "entertainment")
        #expect(learner.suggestion(for: "train ticket", userId: "u")?.categoryKey == "transport")
        #expect(learner.suggestion(for: "hostel fees", userId: "u")?.categoryKey == "rent")
        #expect(learner.suggestion(for: "school fees", userId: "u")?.categoryKey == "education")
        #expect(learner.suggestion(for: "phone recharge", userId: "u")?.categoryKey == "utilities")
    }

    @Test
    func knownBrandHintsWorkBeforeUserTraining() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "starbuck", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "Netflix", userId: "u")?.categoryKey == "subscription")
        #expect(learner.suggestion(for: "BookMyShow movie", userId: "u")?.categoryKey == "entertainment")
        #expect(learner.suggestion(for: "Apollo pharmacy", userId: "u")?.categoryKey == "health")
    }

    @Test
    func weightedSignalsBeatAmbiguousSupportWords() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "hostel fees", userId: "u")?.categoryKey == "rent")
        #expect(learner.suggestion(for: "gym membership", userId: "u")?.categoryKey == "health")
        #expect(learner.suggestion(for: "phone recharge", userId: "u")?.categoryKey == "utilities")
        #expect(learner.suggestion(for: "phone", userId: "u") == nil)
    }

    @Test
    func nativeScriptHindiGujaratiTermsWork() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "चाय", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "કિરાણા", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "પેટ્રોલ", userId: "u")?.categoryKey == "transport")
        #expect(learner.suggestion(for: "બિજલી bill", userId: "u")?.categoryKey == "utilities")
    }

    @Test
    func typoToleranceHandlesCommonLocalInputMistakes() {
        let (learner, _) = makeLearner()

        #expect(learner.suggestion(for: "kiranna", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "petorl", userId: "u")?.categoryKey == "transport")
        #expect(learner.suggestion(for: "bijali bill", userId: "u")?.categoryKey == "utilities")
        #expect(learner.suggestion(for: "grocerry", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "jamwanu", userId: "u")?.categoryKey == "food")
        #expect(learner.suggestion(for: "rikshaw fare", userId: "u")?.categoryKey == "transport")
    }

    @Test
    func tokenizerDropsHinglishFillerWords() {
        let tokens = MerchantCategoryLearner.tokenize("ganne ka juice bhai ghar nu rent")
        #expect(tokens.contains("ganne"))
        #expect(tokens.contains("juice"))
        #expect(tokens.contains("ghar"))
        #expect(tokens.contains("rent"))
        #expect(!tokens.contains("ka"))
        #expect(!tokens.contains("bhai"))
        #expect(!tokens.contains("nu"))
    }

    @Test
    func tokenizerCanonicalizesCommonTypos() {
        let tokens = MerchantCategoryLearner.tokenize("dinnner kiranna petorl")
        #expect(tokens.contains("dinner"))
        #expect(tokens.contains("kirana"))
        #expect(tokens.contains("petrol"))
    }

    @Test
    func personalLearningOverridesTheSeed() {
        // The user files "chai" under entertainment (their chai-cafe hangout)
        // — their own correction must beat the lexicon from then on.
        let (learner, _) = makeLearner()
        learner.recordExample(merchant: "chai", categoryKey: "entertainment", userId: "u")
        #expect(learner.suggestion(for: "chai", userId: "u")?.categoryKey == "entertainment")
    }

    @Test
    func correctionsSuppressRejectedSeedCategory() {
        let (learner, _) = makeLearner()

        learner.recordCorrection(
            merchant: "chai",
            predictedCategory: "food",
            correctedCategory: "entertainment",
            userId: "u"
        )

        #expect(learner.suggestion(for: "chai", userId: "u")?.categoryKey == "entertainment")

        let relatedSuggestion = learner.suggestion(for: "chai hangout", userId: "u")
        #expect(relatedSuggestion == nil || relatedSuggestion?.categoryKey != "food")
    }

    @Test
    func correctionsToOtherStillSuppressWrongSuggestions() {
        let (learner, _) = makeLearner()

        learner.recordCorrection(
            merchant: "chai",
            predictedCategory: "food",
            correctedCategory: "other",
            userId: "u"
        )

        #expect(learner.suggestion(for: "chai", userId: "u") == nil)
    }

    @Test
    func correctionMemoryPersistsAcrossInstances() {
        let (learner, defaults) = makeLearner()
        learner.recordCorrection(
            merchant: "chai",
            predictedCategory: "food",
            correctedCategory: "entertainment",
            userId: "u"
        )

        let revived = MerchantCategoryLearner(defaults: defaults)
        #expect(revived.suggestion(for: "chai", userId: "u")?.categoryKey == "entertainment")
        #expect(revived.suggestion(for: "chai hangout", userId: "u")?.categoryKey != "food")
    }

    @Test
    func seedSuggestionsAreModestConfidence() {
        let (learner, _) = makeLearner()
        let suggestion = learner.suggestion(for: "kirana", userId: "u")
        #expect(suggestion != nil)
        #expect(suggestion!.confidence < 0.7)
    }
}
