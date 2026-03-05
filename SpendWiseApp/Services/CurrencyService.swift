import Foundation

@MainActor
final class CurrencyService: ObservableObject {
    @Published var rates: [String: Double] = [:]
    @Published var isLoading = false
    @Published var error: String?

    var hostCurrency: String = "USD"
    var homeCurrency: String = "USD"

    private let cacheKey = "sw_exchange_rates"
    private let cacheTimestampKey = "sw_exchange_rates_ts"
    private let cacheDuration: TimeInterval = 4 * 3600 // 4 hours

    private let primaryURL = "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json"
    private let fallbackURL = "https://latest.currency-api.pages.dev/v1/currencies/usd.json"

    // MARK: - Fetch Rates

    func fetchRates() async {
        // Check cache first
        if let cached = loadCachedRates() {
            rates = cached
            return
        }

        isLoading = true
        error = nil

        do {
            let fetchedRates = try await fetchFromAPI(url: primaryURL)
            rates = fetchedRates
            cacheRates(fetchedRates)
        } catch {
            // Try fallback
            do {
                let fetchedRates = try await fetchFromAPI(url: fallbackURL)
                rates = fetchedRates
                cacheRates(fetchedRates)
            } catch {
                self.error = "Failed to fetch exchange rates"
            }
        }

        isLoading = false
    }

    private func fetchFromAPI(url: String) async throws -> [String: Double] {
        guard let url = URL(string: url) else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usdRates = json["usd"] as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }

        return usdRates.compactMapValues { value -> Double? in
            if let d = value as? Double { return d }
            if let i = value as? Int { return Double(i) }
            return nil
        }
    }

    // MARK: - Conversion

    func convert(_ amount: Double, from: String, to: String) -> Double {
        guard from != to else { return amount }
        let fromLower = from.lowercased()
        let toLower = to.lowercased()

        // Convert through USD as base
        let fromRate = rates[fromLower] ?? 1.0
        let toRate = rates[toLower] ?? 1.0

        guard fromRate > 0 else { return amount }
        let inUSD = amount / fromRate
        return inUSD * toRate
    }

    func convertToHome(_ amount: Double) -> Double {
        convert(amount, from: hostCurrency, to: homeCurrency)
    }

    func getRate(from: String, to: String) -> Double {
        guard from != to else { return 1.0 }
        let fromRate = rates[from.lowercased()] ?? 1.0
        let toRate = rates[to.lowercased()] ?? 1.0
        guard fromRate > 0 else { return 1.0 }
        return toRate / fromRate
    }

    // MARK: - Caching

    private func cacheRates(_ rates: [String: Double]) {
        if let data = try? JSONSerialization.data(withJSONObject: rates) {
            UserDefaults.standard.set(data, forKey: cacheKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: cacheTimestampKey)
        }
    }

    private func loadCachedRates() -> [String: Double]? {
        let timestamp = UserDefaults.standard.double(forKey: cacheTimestampKey)
        guard timestamp > 0, Date().timeIntervalSince1970 - timestamp < cacheDuration else { return nil }

        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Double] else {
            return nil
        }

        return dict
    }

    // MARK: - Configure

    func configure(hostCurrency: String, homeCurrency: String) {
        self.hostCurrency = hostCurrency
        self.homeCurrency = homeCurrency
    }
}
