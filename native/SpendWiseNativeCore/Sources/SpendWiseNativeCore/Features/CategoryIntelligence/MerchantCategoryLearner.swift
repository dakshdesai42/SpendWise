import Foundation

// MARK: - MerchantCategoryLearner
//
// On-device, per-user merchant→category learning. Every confirmed entry
// (manual, Siri, or approved Wallet import) is a training example; the next
// time a similar merchant appears anywhere — composer, Wallet inbox, Siri
// queue — the learner suggests the category the user actually uses.
//
// Layers, checked in order:
//
//   1. Exact-merchant memory: normalized merchant string → last-used
//      category. The strongest possible signal ("Starbucks is always food
//      *for this user*") and instantly correctable — one new example
//      overwrites the mapping.
//
//   2. Token naive Bayes with Laplace smoothing: generalizes across merchant
//      variants ("STARBUCKS #4821", "Starbucks Coffee") and to unseen
//      merchants sharing vocabulary ("Joe's Coffee House"). At per-user data
//      scale (tens to hundreds of examples) this matches what a CreateML
//      MLTextClassifier learns, but trains incrementally in microseconds per
//      example, persists as a few KB of JSON, has no OS-version gate, and is
//      fully unit-testable. The class is final-but-protocol-shaped
//      (`CategorySuggesting`) so a CreateML-backed model can be swapped in
//      later without touching call sites.
//
//   3. Negative correction memory: when a user changes a wrong suggestion,
//      the original category is explicitly suppressed for that merchant/token
//      pattern so the model learns what not to repeat.
//
//   4. On-device seed intelligence: known-brand hints, multilingual phrase
//      rules, weighted Hindi/Hinglish/Gujarati tokens, and bounded typo
//      tolerance. This gives first-day fluency before a user has enough
//      examples, while personal learning above still wins once corrected.
//
// Everything stays in UserDefaults on the device. No data leaves the phone.

public struct CategorySuggestion: Equatable, Sendable {
    public let categoryKey: String
    /// 0...1. Exact-merchant hits report 0.95; Bayes hits report the
    /// normalized posterior of the winning category.
    public let confidence: Double

    public init(categoryKey: String, confidence: Double) {
        self.categoryKey = categoryKey
        self.confidence = confidence
    }
}

public protocol CategorySuggesting: Sendable {
    func suggestion(for merchant: String, userId: String) -> CategorySuggestion?
    func recordExample(merchant: String, categoryKey: String, userId: String)
    func recordCorrection(merchant: String, predictedCategory: String, correctedCategory: String, userId: String)
}

public final class MerchantCategoryLearner: CategorySuggesting, @unchecked Sendable {
    // MARK: Model state

    private struct ModelState: Codable {
        /// normalized merchant → category key (last write wins).
        var exactMatches: [String: String] = [:]
        /// category → number of training examples.
        var categoryCounts: [String: Int] = [:]
        /// category → token → count.
        var tokenCounts: [String: [String: Int]] = [:]
        /// normalized merchant → rejected category → correction count.
        var negativeExactMatches: [String: [String: Int]] = [:]
        /// rejected category → token → correction count.
        var negativeTokenCounts: [String: [String: Int]] = [:]
        var totalExamples: Int = 0

        enum CodingKeys: String, CodingKey {
            case exactMatches
            case categoryCounts
            case tokenCounts
            case negativeExactMatches
            case negativeTokenCounts
            case totalExamples
        }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            exactMatches = try container.decodeIfPresent([String: String].self, forKey: .exactMatches) ?? [:]
            categoryCounts = try container.decodeIfPresent([String: Int].self, forKey: .categoryCounts) ?? [:]
            tokenCounts = try container.decodeIfPresent([String: [String: Int]].self, forKey: .tokenCounts) ?? [:]
            negativeExactMatches = try container.decodeIfPresent([String: [String: Int]].self, forKey: .negativeExactMatches) ?? [:]
            negativeTokenCounts = try container.decodeIfPresent([String: [String: Int]].self, forKey: .negativeTokenCounts) ?? [:]
            totalExamples = try container.decodeIfPresent(Int.self, forKey: .totalExamples) ?? 0
        }
    }

    // MARK: Configuration

    /// Below this many total examples the Bayes layer stays quiet (exact
    /// matches still fire) — early predictions from 2-3 examples feel random.
    private let minimumExamplesForBayes: Int
    /// Minimum normalized posterior before a Bayes suggestion is surfaced.
    private let confidenceThreshold: Double
    /// Exact-match hits are near-certain but not literally 1 — the user may
    /// have changed their mind since the last entry.
    private let exactMatchConfidence = 0.95
    /// User corrections should overpower fuzzy seed hints and strongly lower
    /// learned scores for the rejected category.
    private let exactNegativeWeight = 8.0
    private let tokenNegativeWeight = 1.75
    private let negativeSuppressionThreshold = 1.0
    /// Cap stored merchants/tokens so the JSON stays small forever.
    private let maxExactMatches = 1000

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "MerchantCategoryLearner")
    private var cache: [String: ModelState] = [:]

    public init(
        defaults: UserDefaults = .standard,
        minimumExamplesForBayes: Int = 5,
        confidenceThreshold: Double = 0.55
    ) {
        self.defaults = defaults
        self.minimumExamplesForBayes = minimumExamplesForBayes
        self.confidenceThreshold = confidenceThreshold
    }

    // MARK: - Public API

    public func suggestion(for merchant: String, userId: String) -> CategorySuggestion? {
        let tokens = Self.tokenize(merchant)
        guard !tokens.isEmpty, !userId.isEmpty else { return nil }

        return queue.sync {
            let state = loadState(userId: userId)

            // Layer 1: exact merchant memory
            let key = tokens.joined(separator: " ")
            if let category = state.exactMatches[key],
               !isNegativelySuppressed(category: category, tokens: tokens, exactKey: key, state: state) {
                return CategorySuggestion(categoryKey: category, confidence: exactMatchConfidence)
            }

            // Layer 2: token naive Bayes (the user's own history)
            if let learned = bayesSuggestion(tokens: tokens, state: state) {
                return learned
            }

            // Layer 3: multilingual seed model — first-day fluency for users
            // who write in English/Hinglish/Gujarati ("dinnner", "ganne ka
            // juice", "bijli bill"). Personal learning above always wins.
            guard let seeded = Self.seedSuggestion(for: merchant, tokens: tokens),
                  !isNegativelySuppressed(category: seeded.categoryKey, tokens: tokens, exactKey: key, state: state) else {
                return nil
            }
            return seeded
        }
    }

    // MARK: - Seed model (English + Hinglish + Gujarati)

    private struct SeedScore {
        var score: Double = 0
        var confidence: Double = 0
        var hits: Int = 0

        mutating func add(weight: Double, confidence newConfidence: Double) {
            score += weight
            confidence = max(confidence, newConfidence)
            hits += 1
        }
    }

    /// Phrase-level rules run before token rules because combinations matter:
    /// "movie ticket" is entertainment, "train ticket" is transport.
    static let seedPhrases: [String: String] = [
        // Food & drink
        "ganne juice": "food",
        "sugarcane juice": "food",
        "nimbu pani": "food",
        "limbu pani": "food",
        "pani puri": "food",
        "pav bhaji": "food",
        "vada pav": "food",
        "masala dosa": "food",
        "filter coffee": "food",
        "cold coffee": "food",
        "cutting chai": "food",
        "chai nashta": "food",
        "chai nasta": "food",
        "chai nasto": "food",
        "chai pani": "food",
        "chai paani": "food",
        "ganne ras": "food",
        "khane ka bill": "food",
        "khana bill": "food",
        "jamva nu": "food",
        "jamvanu bill": "food",
        "rotli shaak": "food",
        "dal rice": "food",
        "daal chawal": "food",
        "rajma chawal": "food",
        "chole bhature": "food",
        "bread butter": "food",
        "ice cream": "food",
        "college mess": "food",
        "office lunch": "food",
        "office dinner": "food",
        "college canteen": "food",
        "school canteen": "food",
        "mess food": "food",
        "food delivery": "food",
        "late night food": "food",
        // Transport
        "uber ride": "transport",
        "uber trip": "transport",
        "ola cab": "transport",
        "auto rickshaw": "transport",
        "bus ticket": "transport",
        "bus pass": "transport",
        "train ticket": "transport",
        "train pass": "transport",
        "local train": "transport",
        "railway ticket": "transport",
        "metro card": "transport",
        "metro recharge": "transport",
        "auto fare": "transport",
        "rickshaw fare": "transport",
        "cab fare": "transport",
        "taxi fare": "transport",
        "petrol pump": "transport",
        "petrol bharaya": "transport",
        "petrol bhara": "transport",
        "petrol bharavya": "transport",
        "fuel refill": "transport",
        "fuel station": "transport",
        // Rent & utilities
        "ghar rent": "rent",
        "ghar ka rent": "rent",
        "ghar nu rent": "rent",
        "ghar bhada": "rent",
        "makaan kiraya": "rent",
        "room rent": "rent",
        "flat rent": "rent",
        "pg rent": "rent",
        "pg fees": "rent",
        "hostel fees": "rent",
        "hostel rent": "rent",
        "society maintenance": "utilities",
        "electricity bill": "utilities",
        "light bill": "utilities",
        "water bill": "utilities",
        "paani bill": "utilities",
        "internet recharge": "utilities",
        "gas cylinder": "utilities",
        "gas bill": "utilities",
        "cylinder refill": "utilities",
        "internet bill": "utilities",
        "wifi bill": "utilities",
        "data pack": "utilities",
        "mobile recharge": "utilities",
        "mobile bill": "utilities",
        "phone recharge": "utilities",
        "phone bill": "utilities",
        "jio recharge": "utilities",
        "airtel recharge": "utilities",
        "wifi recharge": "utilities",
        "insurance premium": "utilities",
        // Health, education, shopping, entertainment
        "doctor fee": "health",
        "doctor ni fee": "health",
        "doctor ki fees": "health",
        "medical store": "health",
        "hospital bill": "health",
        "medicine bill": "health",
        "dawai bill": "health",
        "gym membership": "health",
        "college fees": "education",
        "school fees": "education",
        "exam fees": "education",
        "exam form": "education",
        "tuition fees": "education",
        "coaching fees": "education",
        "library fine": "education",
        "project print": "education",
        "movie ticket": "entertainment",
        "movie night": "entertainment",
        "garba pass": "entertainment",
        "club entry": "entertainment",
        "concert ticket": "entertainment",
        "game pass": "entertainment",
        "monthly subscription": "subscription",
        "annual subscription": "subscription",
        "yearly subscription": "subscription",
        "ott subscription": "subscription",
        "app subscription": "subscription",
        "cloud storage": "subscription",
        "new clothes": "shopping"
    ]

    /// Everyday money words SpendWise's users actually type, mapped to the
    /// app's category keys. Deliberately focused on local/colloquial terms
    /// users type into quick add ("ganne ka juice", "bijli bill", "petrol").
    /// Personal learning above always wins when the user corrects a category.
    static let seedLexicon: [String: String] = [
        // Food & groceries
        "breakfast": "food", "brunch": "food", "lunch": "food", "dinner": "food",
        "snack": "food", "snacks": "food", "meal": "food", "meals": "food",
        "coffee": "food", "tea": "food", "cafe": "food", "restaurant": "food",
        "diner": "food", "canteen": "food", "mess": "food", "groceries": "food",
        "grocery": "food", "vegetables": "food", "veggies": "food", "fruit": "food",
        "fruits": "food", "milk": "food", "bread": "food", "eggs": "food",
        "takeout": "food", "delivery": "food", "bakery": "food", "biscuit": "food",
        "biscuits": "food", "chocolate": "food", "sandwich": "food", "burger": "food",
        "pizza": "food", "noodles": "food", "ramen": "food", "sushi": "food",
        "taco": "food", "wrap": "food", "salad": "food", "smoothie": "food",
        "chai": "food", "chay": "food", "khana": "food", "khaana": "food",
        "khane": "food", "khavo": "food", "khavanu": "food", "jamadu": "food",
        "jamvanu": "food", "jamva": "food", "nasto": "food", "nashta": "food",
        "naasto": "food", "nashto": "food", "tiffin": "food",
        "kirana": "food", "kirane": "food", "sabzi": "food", "sabji": "food",
        "shaak": "food", "shak": "food", "dudh": "food", "doodh": "food",
        "mithai": "food", "farsan": "food", "thepla": "food", "khakhra": "food",
        "dhokla": "food", "khaman": "food", "locho": "food", "bhajiya": "food",
        "pakoda": "food", "pakora": "food", "puff": "food", "fafda": "food",
        "jalebi": "food", "sev": "food", "usal": "food", "paan": "food",
        "pan": "food", "kulfi": "food", "falooda": "food",
        "dhaba": "food", "thali": "food", "biryani": "food", "dosa": "food",
        "ganna": "food", "ganne": "food", "ganney": "food", "sugarcane": "food",
        "juice": "food", "ras": "food", "nimbu": "food", "limbu": "food",
        "lassi": "food", "chaas": "food", "buttermilk": "food",
        "samosa": "food", "kachori": "food", "vadapav": "food", "vada": "food",
        "pavbhaji": "food", "panipuri": "food", "puri": "food", "golgappa": "food",
        "dabeli": "food", "poha": "food", "idli": "food", "uttapam": "food",
        "maggi": "food", "maggie": "food", "paratha": "food", "roti": "food",
        "chapati": "food", "naan": "food", "kulcha": "food", "chole": "food",
        "rajma": "food", "dal": "food", "daal": "food", "bhel": "food",
        "khichdi": "food", "rotli": "food", "rotla": "food",
        "chaat": "food", "momos": "food",
        "चाय": "food", "खाना": "food", "किराना": "food", "सब्जी": "food",
        "दूध": "food", "जूस": "food", "નાસ્તો": "food", "જમવાનું": "food",
        "કિરાણા": "food", "શાક": "food", "દૂધ": "food", "રસ": "food",
        "ચા": "food",
        // Transport
        "auto": "transport", "rickshaw": "transport", "riksha": "transport",
        "ricksha": "transport", "petrol": "transport", "gaadi": "transport",
        "gadi": "transport", "savari": "transport", "metro": "transport",
        "train": "transport", "railway": "transport", "local": "transport",
        "bus": "transport", "cab": "transport", "taxi": "transport",
        "parking": "transport", "fare": "transport",
        "toll": "transport", "diesel": "transport", "cng": "transport",
        "fuel": "transport", "scooty": "transport", "activa": "transport",
        "flight": "transport", "airport": "transport", "commute": "transport",
        "ride": "transport", "trip": "transport", "rail": "transport",
        "station": "transport", "fastag": "transport", "fasttag": "transport",
        "garage": "transport", "mechanic": "transport", "bike": "transport",
        "પેટ્રોલ": "transport", "રિક્ષા": "transport", "ઓટો": "transport",
        "બસ": "transport", "ટ્રેન": "transport", "મેટ્રો": "transport",
        "पेट्रोल": "transport", "रिक्शा": "transport", "ऑटो": "transport",
        "बस": "transport", "ट्रेन": "transport", "मेट्रो": "transport",
        // Rent & home
        "rent": "rent", "bhada": "rent", "bhadu": "rent", "kiraya": "rent",
        "kiraaya": "rent", "flat": "rent", "pg": "rent",
        "hostel": "rent", "housing": "rent", "apartment": "rent",
        "deposit": "rent", "makaan": "rent", "ghar": "rent",
        "ભાડું": "rent", "કિરાયો": "rent", "भाड़ा": "rent", "किराया": "rent",
        // Utilities & phone
        "bijli": "utilities", "electricity": "utilities", "lightbill": "utilities",
        "waterbill": "utilities", "paani": "utilities", "gas": "utilities",
        "cylinder": "utilities", "wifi": "utilities", "internet": "utilities",
        "broadband": "utilities", "recharge": "utilities", "prepaid": "utilities",
        "postpaid": "utilities", "electric": "utilities", "power": "utilities",
        "water": "utilities", "utility": "utilities", "utilities": "utilities",
        "bills": "utilities", "insurance": "utilities", "premium": "subscription",
        "data": "utilities", "fiber": "utilities", "fibre": "utilities",
        "વીજળી": "utilities", "બિજલી": "utilities", "પાણી": "utilities",
        "રિચાર્જ": "utilities", "बिजली": "utilities", "पानी": "utilities",
        "रिचार्ज": "utilities",
        // Health
        "dawai": "health", "dava": "health", "davai": "health", "dawa": "health",
        "doctor": "health", "clinic": "health", "hospital": "health",
        "medicine": "health", "medical": "health", "chemist": "health",
        "pharmacy": "health", "pharma": "health", "dentist": "health",
        "therapy": "health", "physio": "health", "lab": "health",
        "xray": "health", "vaccine": "health", "gym": "health",
        "fitness": "health", "દવા": "health", "દવાઈ": "health",
        "डॉक्टर": "health", "दवाई": "health", "दवा": "health",
        // Education
        "kitab": "education", "padhai": "education", "padhaai": "education",
        "fees": "education", "fee": "education", "tuition": "education",
        "coaching": "education", "college": "education", "school": "education",
        "exam": "education", "book": "education", "books": "education",
        "course": "education", "class": "education", "notebook": "education",
        "xerox": "education", "printout": "education", "assignment": "education",
        "project": "education", "library": "education", "stationery": "education",
        "પુસ્તક": "education", "શાળા": "education", "કોલેજ": "education",
        "किताब": "education", "स्कूल": "education", "कॉलेज": "education",
        // Shopping
        "kapda": "shopping", "kapde": "shopping", "bazaar": "shopping", "bazar": "shopping",
        "dukan": "shopping", "dukaan": "shopping", "mall": "shopping",
        "clothes": "shopping", "clothing": "shopping", "shoes": "shopping",
        "market": "shopping", "shirt": "shopping", "jeans": "shopping",
        "dress": "shopping", "saree": "shopping", "kurti": "shopping",
        "sneakers": "shopping", "makeup": "shopping", "cosmetics": "shopping",
        "electronics": "shopping", "laptop": "shopping", "phone": "shopping",
        "કપડા": "shopping", "કપડાં": "shopping", "બજાર": "shopping",
        "कपड़े": "shopping", "बाजार": "shopping",
        // Entertainment
        "movie": "entertainment", "cinema": "entertainment", "picture": "entertainment",
        "concert": "entertainment", "party": "entertainment", "garba": "entertainment",
        "game": "entertainment", "games": "entertainment", "outing": "entertainment",
        "hangout": "entertainment", "club": "entertainment", "show": "entertainment",
        "film": "entertainment", "arcade": "entertainment",
        "મૂવી": "entertainment", "ગરબા": "entertainment", "ફિલ્મ": "entertainment",
        "मूवी": "entertainment", "फिल्म": "entertainment",
        // Subscriptions
        "subscription": "subscription", "subscriptions": "subscription",
        "membership": "subscription", "plan": "subscription", "ott": "subscription",
        "cloud": "subscription", "software": "subscription", "saas": "subscription",
    ]

    private static let highSignalTokens: Set<String> = [
        "breakfast", "lunch", "dinner", "chai", "khana", "jamvanu", "nashta",
        "nasto", "kirana", "grocery", "groceries", "tiffin", "petrol",
        "rickshaw", "auto", "metro", "rent", "bhada", "kiraya", "bijli",
        "recharge", "doctor", "dawai", "medicine", "movie", "garba",
        "subscription"
    ]

    private static let supportOnlyTokens: Set<String> = [
        "fee", "fees", "premium", "plan", "membership", "phone", "data",
        "station", "market", "deposit", "project", "library"
    ]

    private static let tokenAliases: [String: String] = [
        "dinnner": "dinner", "dinneer": "dinner", "diner": "dinner",
        "dinnar": "dinner",
        "brekfast": "breakfast", "breakfst": "breakfast", "breakfas": "breakfast",
        "lanch": "lunch", "lunh": "lunch", "lunc": "lunch",
        "grocerry": "grocery", "groccery": "grocery", "grosery": "grocery",
        "kiranna": "kirana", "kiraana": "kirana", "kiranae": "kirane",
        "sabjee": "sabzi", "shabji": "sabzi", "subzi": "sabzi",
        "shaak": "shaak", "saak": "shaak", "shak": "shaak",
        "jamwanu": "jamvanu", "jmvanu": "jamvanu", "jamvanuu": "jamvanu",
        "nassta": "nashta", "nasta": "nashta",
        "vadapao": "vadapav", "vadapaav": "vadapav", "vadapavv": "vadapav",
        "paavbhaji": "pavbhaji", "pavbhajii": "pavbhaji",
        "paanipuri": "panipuri", "panipuree": "panipuri", "panipuri": "panipuri",
        "maggie": "maggi", "ganney": "ganne", "ganneka": "ganne",
        "rikshaw": "rickshaw", "riksha": "rickshaw", "ricksha": "rickshaw",
        "rikhshaw": "rickshaw", "riksaw": "rickshaw",
        "petorl": "petrol", "petrolpump": "petrol", "petrool": "petrol",
        "fasttag": "fastag",
        "gadi": "gaadi",
        "kiraaya": "kiraya", "kiraya": "kiraya",
        "dava": "dawai", "davai": "dawai", "dawa": "dawai",
        "medicin": "medicine", "medecine": "medicine",
        "bijali": "bijli", "bijalee": "bijli", "bijlee": "bijli",
        "recharg": "recharge", "rechage": "recharge",
        "lightbill": "lightbill", "waterbill": "waterbill",
        "subscribtion": "subscription", "subcription": "subscription"
    ]

    static func seedSuggestion(for merchant: String, tokens: [String]) -> CategorySuggestion? {
        var scores: [String: SeedScore] = [:]

        func addSignal(category: String, weight: Double, confidence: Double) {
            scores[category, default: SeedScore()].add(weight: weight, confidence: confidence)
        }

        // Known brands are strong first-day hints, but not absolute: user
        // history already won above, and phrase/token evidence below can
        // override an ambiguous brand-like word.
        if let brandCategory = MerchantLogoCatalog.suggestedCategory(for: merchant) {
            addSignal(category: brandCategory, weight: 1.7, confidence: 0.72)
        }

        let phrase = tokens.joined(separator: " ")
        if !phrase.isEmpty {
            let paddedPhrase = " \(phrase) "
            let phraseMatches = seedPhrases
                .filter { paddedPhrase.contains(" \($0.key) ") }
                .sorted { $0.key.count > $1.key.count }
            for match in phraseMatches {
                let wordBonus = min(Double(match.key.split(separator: " ").count) * 0.08, 0.3)
                addSignal(category: match.value, weight: 1.9 + wordBonus, confidence: 0.72)
            }
        }

        for token in tokens {
            if let category = seedLexicon[token] {
                addSignal(category: category, weight: tokenWeight(for: token), confidence: 0.6)
            }
        }

        for fuzzy in fuzzySeedMatches(tokens: tokens) {
            addSignal(category: fuzzy.category, weight: fuzzy.weight, confidence: fuzzy.confidence)
        }

        guard let best = scores.max(by: { left, right in
            if left.value.score != right.value.score {
                return left.value.score < right.value.score
            }
            return left.value.confidence < right.value.confidence
        }) else {
            return nil
        }

        let runnerUpScore = scores
            .filter { $0.key != best.key }
            .map(\.value.score)
            .max() ?? 0
        let margin = best.value.score - runnerUpScore
        guard best.value.score >= 0.7, margin >= 0.2 || best.value.score >= 1.45 else {
            return nil
        }

        let confidence = min(
            0.78,
            max(best.value.confidence, 0.5 + (best.value.score * 0.055) + min(margin, 2.0) * 0.035)
        )
        return CategorySuggestion(categoryKey: best.key, confidence: confidence)
    }

    private static func tokenWeight(for token: String) -> Double {
        if highSignalTokens.contains(token) { return 1.15 }
        if supportOnlyTokens.contains(token) { return 0.55 }
        return 1.0
    }

    private static func fuzzySeedMatches(tokens: [String]) -> [(category: String, weight: Double, confidence: Double)] {
        var matches: [(category: String, weight: Double, confidence: Double)] = []
        var seen: Set<String> = []

        for token in tokens where token.count >= 5 && seedLexicon[token] == nil {
            for (seed, category) in seedLexicon where seed.count >= 5 {
                guard token != seed, token.first == seed.first else { continue }
                let limit = max(token.count, seed.count) >= 8 ? 2 : 1
                if editDistance(token, seed, maxDistance: limit) <= limit {
                    let key = "\(token)|\(seed)|\(category)"
                    guard !seen.contains(key) else { continue }
                    seen.insert(key)
                    matches.append((category: category, weight: 0.65, confidence: 0.53))
                }
            }
        }
        return matches
    }

    /// Records a confirmed merchant→category pairing. Call on every
    /// successful entry submission — confirmations and corrections are the
    /// same operation here (the newest example simply wins).
    public func recordExample(merchant: String, categoryKey: String, userId: String) {
        let tokens = Self.tokenize(merchant)
        let category = categoryKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !tokens.isEmpty, !category.isEmpty, !userId.isEmpty else { return }
        // "other" is the app's fallback bucket, not a signal — learning it
        // would teach the model to suggest the absence of a decision.
        guard category != "other" else { return }

        queue.sync {
            var state = loadState(userId: userId)
            applyPositiveExample(tokens: tokens, category: category, to: &state)
            saveState(state, userId: userId)
        }
    }

    /// Records an explicit correction. The corrected category is learned as a
    /// positive example, while the rejected category is stored as an
    /// anti-memory that suppresses future repeats of the same mistake.
    public func recordCorrection(
        merchant: String,
        predictedCategory: String,
        correctedCategory: String,
        userId: String
    ) {
        let tokens = Self.tokenize(merchant)
        let predicted = predictedCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let corrected = correctedCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !tokens.isEmpty, !predicted.isEmpty, !corrected.isEmpty, !userId.isEmpty else { return }
        guard predicted != corrected else {
            recordExample(merchant: merchant, categoryKey: correctedCategory, userId: userId)
            return
        }

        queue.sync {
            var state = loadState(userId: userId)

            if corrected != "other" {
                applyPositiveExample(tokens: tokens, category: corrected, to: &state)
            }
            if predicted != "other" {
                applyNegativeExample(tokens: tokens, rejectedCategory: predicted, to: &state)
            }

            saveState(state, userId: userId)
        }
    }

    /// Wipes the model for a user (account deletion / sign-out hygiene).
    public func reset(userId: String) {
        queue.sync {
            cache.removeValue(forKey: userId)
            defaults.removeObject(forKey: Self.storageKey(userId: userId))
        }
    }

    // MARK: - Bayes

    private func bayesSuggestion(tokens: [String], state: ModelState) -> CategorySuggestion? {
        guard state.totalExamples >= minimumExamplesForBayes else { return nil }

        // Require vocabulary overlap — with zero known tokens the posterior
        // collapses to the prior and would always suggest the most common
        // category, which reads as noise to the user.
        let knownTokens = tokens.filter { token in
            state.tokenCounts.values.contains { $0[token] != nil }
        }
        guard !knownTokens.isEmpty else { return nil }

        let vocabularySize = Set(state.tokenCounts.values.flatMap(\.keys)).count
        guard vocabularySize > 0 else { return nil }

        var logScores: [String: Double] = [:]
        let exactKey = tokens.joined(separator: " ")
        for (category, count) in state.categoryCounts where count > 0 {
            let prior = Double(count) / Double(state.totalExamples)
            var score = log(prior)
            let categoryTokens = state.tokenCounts[category] ?? [:]
            let categoryTokenTotal = categoryTokens.values.reduce(0, +)
            for token in tokens {
                let tokenCount = categoryTokens[token] ?? 0
                // Laplace smoothing
                score += log(Double(tokenCount + 1) / Double(categoryTokenTotal + vocabularySize))
            }
            score -= negativePenalty(category: category, tokens: tokens, exactKey: exactKey, state: state)
            logScores[category] = score
        }

        guard let best = logScores.max(by: { $0.value < $1.value }) else { return nil }

        // Normalize via softmax (shift by max for numerical stability).
        let maxScore = best.value
        let expSum = logScores.values.reduce(0.0) { $0 + exp($1 - maxScore) }
        let posterior = 1.0 / expSum

        guard posterior >= confidenceThreshold else { return nil }
        return CategorySuggestion(categoryKey: best.key, confidence: posterior)
    }

    private func applyPositiveExample(tokens: [String], category: String, to state: inout ModelState) {
        let key = tokens.joined(separator: " ")
        if state.exactMatches[key] == nil, state.exactMatches.count >= maxExactMatches {
            // Drop an arbitrary old entry to stay bounded; Bayes retains
            // the vocabulary signal regardless.
            if let victim = state.exactMatches.keys.first {
                state.exactMatches.removeValue(forKey: victim)
            }
        }
        state.exactMatches[key] = category

        state.categoryCounts[category, default: 0] += 1
        for token in tokens {
            state.tokenCounts[category, default: [:]][token, default: 0] += 1
        }
        state.totalExamples += 1
    }

    private func applyNegativeExample(tokens: [String], rejectedCategory: String, to state: inout ModelState) {
        let key = tokens.joined(separator: " ")
        state.negativeExactMatches[key, default: [:]][rejectedCategory, default: 0] += 1
        for token in tokens {
            state.negativeTokenCounts[rejectedCategory, default: [:]][token, default: 0] += 1
        }
    }

    private func isNegativelySuppressed(
        category: String,
        tokens: [String],
        exactKey: String,
        state: ModelState
    ) -> Bool {
        negativePenalty(category: category, tokens: tokens, exactKey: exactKey, state: state) >= negativeSuppressionThreshold
    }

    private func negativePenalty(
        category: String,
        tokens: [String],
        exactKey: String,
        state: ModelState
    ) -> Double {
        let category = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !category.isEmpty else { return 0 }

        let exactPenalty = Double(state.negativeExactMatches[exactKey]?[category] ?? 0) * exactNegativeWeight
        let rejectedTokens = state.negativeTokenCounts[category] ?? [:]
        let tokenPenalty = tokens.reduce(0.0) { partial, token in
            partial + (Double(rejectedTokens[token] ?? 0) * tokenNegativeWeight)
        }
        return exactPenalty + tokenPenalty
    }

    // MARK: - Tokenization

    private static let noiseTokens: Set<String> = [
        "the", "and", "for", "pos", "debit", "credit", "card", "payment",
        "purchase", "pvt", "ltd", "llc", "inc", "corp", "com", "www", "http",
        "https", "upi", "neft", "imps", "txn", "ref",
        // Hinglish/Gujarati filler words in phrases like "ganne ka juice",
        // "kirane se", "bhai ka petrol". Dropping these makes matching
        // resilient without needing a full language model.
        "ka", "ki", "ke", "ko", "se", "me", "mein", "mai", "wala", "wali",
        "wale", "aur", "bhai", "uncle", "aunty", "ji", "har", "dar",
        "nu", "ni", "na", "ne", "ma", "maa", "thi", "mate", "sathe",
        "par", "pe", "of", "from", "at", "in"
    ]

    static func tokenize(_ merchant: String) -> [String] {
        merchant
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .compactMap { rawToken -> String? in
                let token = tokenAliases[rawToken] ?? rawToken
                guard !token.isEmpty,
                      !noiseTokens.contains(token),
                      !token.allSatisfy(\.isNumber) else {
                    return nil
                }
                guard token.count >= 3 || seedLexicon[token] != nil else {
                    return nil
                }
                return token
            }
    }

    private static func editDistance(_ lhs: String, _ rhs: String, maxDistance: Int) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard abs(left.count - right.count) <= maxDistance else {
            return maxDistance + 1
        }

        var previous = Array(0...right.count)
        var current = Array(repeating: 0, count: right.count + 1)

        for (leftIndex, leftCharacter) in left.enumerated() {
            current[0] = leftIndex + 1
            var rowMinimum = current[0]

            for (rightIndex, rightCharacter) in right.enumerated() {
                if leftCharacter == rightCharacter {
                    current[rightIndex + 1] = previous[rightIndex]
                } else {
                    current[rightIndex + 1] = min(
                        previous[rightIndex],
                        previous[rightIndex + 1],
                        current[rightIndex]
                    ) + 1
                }
                rowMinimum = min(rowMinimum, current[rightIndex + 1])
            }

            if rowMinimum > maxDistance {
                return maxDistance + 1
            }

            swap(&previous, &current)
        }

        return previous[right.count]
    }

    // MARK: - Persistence

    private static func storageKey(userId: String) -> String {
        "merchantLearner.model.\(userId)"
    }

    private func loadState(userId: String) -> ModelState {
        if let cached = cache[userId] { return cached }
        guard let data = defaults.data(forKey: Self.storageKey(userId: userId)),
              let state = try? JSONDecoder().decode(ModelState.self, from: data) else {
            return ModelState()
        }
        cache[userId] = state
        return state
    }

    private func saveState(_ state: ModelState, userId: String) {
        cache[userId] = state
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.storageKey(userId: userId))
    }
}
