import Foundation

/// A resolved merchant entity used across display, logos, grouping, search,
/// and category hints. This keeps SpendWise from treating every merchant as
/// loose text while still staying deterministic and fully on-device.
public struct MerchantIdentity: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case catalogBrand
        case canonicalCorrection
        case userEntered
        case statementNormalized
        case fallback
    }

    /// Stable grouping key. Known brands use their domain; local merchants use
    /// a normalized, diacritic-insensitive display key.
    public let id: String
    public let displayName: String
    public let normalizedKey: String
    public let domain: String?
    public let logoURL: URL?
    public let suggestedCategory: String?
    public let correctedDisplayName: String?
    public let source: Source
    public let confidence: Double

    public var isKnownBrand: Bool { domain != nil }
}

public enum MerchantIdentityResolver {
    private static let fallbackConfidence = 0.2
    private static let userEnteredConfidence = 0.68
    private static let statementConfidence = 0.74
    private static let brandConfidence = 0.96
    private static let correctionConfidence = 0.9

    private static let corporateSuffixTokens: Set<String> = [
        "inc", "llc", "ltd", "limited", "pvt", "private", "corp", "co"
    ]

    // Resolving an identity runs regex normalization + catalog lookups and is
    // called several times per expense row on every render (display name, logo,
    // search). Memoize the result in a bounded, self-evicting cache so scrolling
    // doesn't re-resolve the same merchants over and over. NSCache stores class
    // instances only, so results are boxed.
    private final class IdentityBox {
        let value: MerchantIdentity
        init(_ value: MerchantIdentity) { self.value = value }
    }

    private static let identityCache: NSCache<NSString, IdentityBox> = {
        let cache = NSCache<NSString, IdentityBox>()
        cache.countLimit = 1000
        return cache
    }()

    private static func cachedIdentity(forKey key: String, compute: () -> MerchantIdentity) -> MerchantIdentity {
        if let box = identityCache.object(forKey: key as NSString) { return box.value }
        let value = compute()
        identityCache.setObject(IdentityBox(value), forKey: key as NSString)
        return value
    }

    public static func identity(
        forMerchant merchant: String,
        category: String = "other",
        type: EntryType = .expense
    ) -> MerchantIdentity? {
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return cachedIdentity(forKey: "m|\(trimmed)|\(category)|\(type.rawValue)") {
            let normalized = MerchantNormalizer.normalizedDisplayName(
                from: trimmed,
                category: category,
                type: type
            )
            return resolve(
                rawInput: trimmed,
                candidate: normalized,
                category: category,
                type: type,
                explicitUserEntry: true
            )
        }
    }

    public static func identity(
        fromRawNote note: String,
        category: String,
        type: EntryType = .expense
    ) -> MerchantIdentity {
        cachedIdentity(forKey: "n|\(note)|\(category)|\(type.rawValue)") {
            let normalized = MerchantNormalizer.normalizedDisplayName(
                from: note,
                category: category,
                type: type
            )
            return resolve(
                rawInput: note,
                candidate: normalized,
                category: category,
                type: type,
                explicitUserEntry: false
            )
        }
    }

    public static func identity(for expense: Expense) -> MerchantIdentity {
        // Key on every field that feeds resolution so an edited expense
        // re-resolves while an unchanged one is served from cache.
        let key = [
            "e", expense.id, expense.merchantId ?? "", expense.merchant ?? "",
            expense.merchantNormalizedKey ?? "", expense.merchantDomain ?? "",
            expense.merchantIdentitySource ?? "", "\(expense.merchantIdentityConfidence ?? 0)",
            expense.category, expense.note, expense.type.rawValue
        ].joined(separator: "|")
        return cachedIdentity(forKey: key) {
            if let persisted = persistedIdentity(for: expense) {
                return persisted
            }
            if let merchant = expense.merchant?.trimmingCharacters(in: .whitespacesAndNewlines),
               !merchant.isEmpty,
               let identity = identity(forMerchant: merchant, category: expense.category, type: expense.type) {
                return identity
            }
            return identity(fromRawNote: expense.note, category: expense.category, type: expense.type)
        }
    }

    private static func persistedIdentity(for expense: Expense) -> MerchantIdentity? {
        guard let id = expense.merchantId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }

        let displayName: String
        if let merchant = expense.merchant?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            displayName = merchant
        } else {
            displayName = MerchantNormalizer.normalizedDisplayName(
                from: expense.note,
                category: expense.category,
                type: expense.type
            )
        }

        let domain = expense.merchantDomain
            ?? (id.hasPrefix("brand:") ? String(id.dropFirst("brand:".count)) : nil)
        let source = expense.merchantIdentitySource
            .flatMap(MerchantIdentity.Source.init(rawValue:))
            ?? (domain == nil ? .userEntered : .catalogBrand)
        let confidence = expense.merchantIdentityConfidence
            ?? (domain == nil ? userEnteredConfidence : brandConfidence)
        let normalized = expense.merchantNormalizedKey ?? normalizedKey(for: displayName)

        return MerchantIdentity(
            id: id,
            displayName: displayName,
            normalizedKey: normalized,
            domain: domain,
            logoURL: domain.flatMap { URL(string: "https://www.google.com/s2/favicons?domain=\($0)&sz=128") },
            suggestedCategory: MerchantLogoCatalog.suggestedCategory(for: displayName),
            correctedDisplayName: nil,
            source: source,
            confidence: confidence
        )
    }

    public static func sameMerchant(_ lhs: String, _ rhs: String) -> Bool {
        guard let left = identity(forMerchant: lhs),
              let right = identity(forMerchant: rhs) else {
            return false
        }
        return left.id == right.id
    }

    public static func normalizedKey(for value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ")
            .map(String.init)
            .filter { !corporateSuffixTokens.contains($0) }
            .joined(separator: " ")
    }

    private static func resolve(
        rawInput: String,
        candidate: String,
        category: String,
        type: EntryType,
        explicitUserEntry: Bool
    ) -> MerchantIdentity {
        let trimmedRaw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = CategoryIcon.info(for: category).label
        let candidateName = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayCandidate = candidateName.isEmpty ? fallbackName : candidateName

        let catalogDisplay = MerchantLogoCatalog.canonicalDisplayName(for: displayCandidate)
            ?? MerchantLogoCatalog.canonicalDisplayName(for: trimmedRaw)
        let displayName = catalogDisplay ?? displayCandidate
        let domain = MerchantLogoCatalog.domain(for: displayName)
            ?? MerchantLogoCatalog.domain(for: displayCandidate)
            ?? MerchantLogoCatalog.domain(for: trimmedRaw)
        let suggestedCategory = MerchantLogoCatalog.suggestedCategory(for: displayName)
            ?? MerchantLogoCatalog.suggestedCategory(for: displayCandidate)
            ?? MerchantLogoCatalog.suggestedCategory(for: trimmedRaw)
        let correction = MerchantLogoCatalog.correctedDisplayName(for: trimmedRaw)
            ?? MerchantLogoCatalog.correctedDisplayName(for: displayCandidate)

        let normalized = normalizedKey(for: displayName)
        let isFallback = trimmedRaw.isEmpty || normalized == normalizedKey(for: fallbackName)
        let id: String
        let source: MerchantIdentity.Source
        let confidence: Double

        if let domain {
            id = "brand:\(domain.lowercased())"
            if correction != nil {
                source = .canonicalCorrection
                confidence = correctionConfidence
            } else {
                source = .catalogBrand
                confidence = brandConfidence
            }
        } else if isFallback {
            id = "fallback:\(type.rawValue):\(normalizedKey(for: category))"
            source = .fallback
            confidence = fallbackConfidence
        } else {
            id = "merchant:\(normalized)"
            source = explicitUserEntry ? .userEntered : .statementNormalized
            confidence = explicitUserEntry ? userEnteredConfidence : statementConfidence
        }

        return MerchantIdentity(
            id: id,
            displayName: displayName,
            normalizedKey: normalized,
            domain: domain,
            logoURL: domain.flatMap { URL(string: "https://www.google.com/s2/favicons?domain=\($0)&sz=128") },
            suggestedCategory: suggestedCategory,
            correctedDisplayName: correction,
            source: source,
            confidence: confidence
        )
    }
}

public extension Expense {
    func withResolvedMerchantIdentity() -> Expense {
        var copy = self
        let identity = MerchantIdentityResolver.identity(for: copy)

        let hasMerchant = copy.merchant?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if hasMerchant || identity.source != .fallback {
            copy.merchant = identity.displayName
        }

        copy.merchantId = identity.id
        copy.merchantNormalizedKey = identity.normalizedKey
        copy.merchantDomain = identity.domain
        copy.merchantIdentitySource = identity.source.rawValue
        copy.merchantIdentityConfidence = identity.confidence
        return copy
    }
}
