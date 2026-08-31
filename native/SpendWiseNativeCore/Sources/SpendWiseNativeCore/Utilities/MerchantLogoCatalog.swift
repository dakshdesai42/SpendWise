import Foundation

// MARK: - MerchantLogoCatalog
//
// Maps cleaned merchant names to brand domains so the UI can show real
// merchant logos (via Google's keyless favicon service) instead of generic
// category icons. Deliberately curated rather than guessed:
//
//   - No "merchantname.com" heuristics — a wrong logo is worse than no logo,
//     and guessing leaks arbitrary merchant strings to the network.
//   - Unknown merchants simply fall back to the category icon, so the
//     feature degrades to exactly today's UI.
//
// The icon service only ever sees a known brand domain (e.g. "uber.com"),
// never the user's raw statement text.

public enum MerchantLogoCatalog {
    // MARK: - Combined resolution (the fast path)
    //
    // PERFORMANCE LAW: the catalog is asked about the same string many
    // times per keystroke (logo, category, correction, status line). All
    // public API funnels through ONE resolve with:
    //   - catalog tokens normalized ONCE at first touch, never per query
    //   - containment candidates bucketed by first word (≈832 → a handful)
    //   - typo candidates bucketed by first character + length window
    //   - a small LRU cache over recent queries, misses included

    /// Everything the catalog knows about one merchant string, in one hit.
    public struct MerchantResolution: Equatable, Sendable {
        public let token: String
        public let domain: String
        public let displayName: String
        public let category: String?
    }

    public static func resolve(for merchant: String) -> MerchantResolution? {
        let normalized = normalize(merchant)
        guard !normalized.isEmpty else { return nil }

        cacheLock.lock()
        if let hit = resolutionCache[normalized] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let resolution = computeMatch(normalized: normalized).map { match in
            MerchantResolution(
                token: match.token,
                domain: match.domain,
                displayName: displayNames[match.token] ?? titleCase(match.token),
                category: categoryHints[match.token]
            )
        }

        cacheLock.lock()
        if resolutionCache.count >= 128, let oldest = cacheOrder.first {
            resolutionCache.removeValue(forKey: oldest)
            cacheOrder.removeFirst()
        }
        resolutionCache[normalized] = resolution
        cacheOrder.append(normalized)
        cacheLock.unlock()
        return resolution
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var resolutionCache: [String: MerchantResolution?] = [:]
    nonisolated(unsafe) private static var cacheOrder: [String] = []

    /// Brand domain for a cleaned merchant name, or nil when unknown.
    ///
    /// Matching is word-bounded, not substring: "Granola Bar" must NOT match
    /// "ola", "Pineapple Stand" must not match "apple". Longest matcher wins
    /// so "uber eats" beats "uber".
    public static func domain(for merchant: String) -> String? {
        resolve(for: merchant)?.domain
    }

    /// Conservative default category for a known brand, or nil when the
    /// merchant is too ambiguous. User history still wins over this hint.
    public static func suggestedCategory(for merchant: String) -> String? {
        resolve(for: merchant)?.category
    }

    /// Clean display name for a known brand. Useful when the user types a
    /// close misspelling like "starbuck" and the app should save "Starbucks".
    public static func canonicalDisplayName(for merchant: String) -> String? {
        resolve(for: merchant)?.displayName
    }

    /// Returns a correction only when the normalized brand differs from what
    /// the user typed. Casing-only cleanup stays quiet in the UI.
    public static func correctedDisplayName(for merchant: String) -> String? {
        guard let canonical = canonicalDisplayName(for: merchant),
              normalize(canonical) != normalize(merchant) else {
            return nil
        }
        return canonical
    }

    /// Generic-English-word brands restricted to leading-position matches.
    private static let firstWordOnlyTokens: Set<String> = [
        "wise", "discover", "cox", "chase", "visible", "shell",
        "delta", "citi", "peacock", "apple", "target", "ola", "cred",
        "gap", "coach", "vans", "marathon", "progressive", "calm",
        "medium", "zoom", "linear", "cursor", "render", "brilliant",
        "porter", "finish line", "boat", "noise", "slice", "ring",
        "bird", "spin", "lime", "ally", "stash", "ro"
    ]

    /// Lowercase, punctuation → spaces, collapsed whitespace.
    /// "McDonald's" → "mcdonald s", so the word-bounded "mcdonald" matches.
    private static func normalize(_ value: String) -> String {
        value
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ")
            .joined(separator: " ")
    }

    /// Where brand icons are fetched from.
    ///
    /// Set once at launch to the app's own backend so icon requests carry the
    /// SERVER's IP rather than each user's. Left nil, no logo is shown at all
    /// — deliberately: falling back to fetching Google directly would quietly
    /// reintroduce the leak this indirection exists to close.
    ///
    /// The device used to call `google.com/s2/favicons` itself. The merchant
    /// text never left the phone (only curated brand domains are ever asked
    /// for), but the request still told Google, tied to that user's IP, which
    /// brands this person transacts with and when they opened the app.
    nonisolated(unsafe) public private(set) static var iconProxyBaseURL: URL?

    public static func configureIconProxy(baseURL: URL?) {
        iconProxyBaseURL = baseURL
    }

    /// Icon URL for a merchant, or nil when the merchant isn't in the catalog
    /// or no proxy has been configured.
    public static func logoURL(for merchant: String, size: Int = 128) -> URL? {
        guard let domain = domain(for: merchant),
              let base = iconProxyBaseURL,
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { return nil }
        components.path = components.path.hasSuffix("/") ? components.path + "icons" : components.path + "/icons"
        components.queryItems = [
            URLQueryItem(name: "domain", value: domain),
            URLQueryItem(name: "sz", value: String(size)),
        ]
        return components.url
    }

    // MARK: - Prebuilt index (computed once, on first touch)

    private struct IndexedEntry {
        let token: String     // normalized
        let domain: String
    }

    private static let indexedEntries: [IndexedEntry] =
        domains.map { IndexedEntry(token: normalize($0.key), domain: $0.value) }

    /// Normalized token → domain, for O(1) exact hits.
    private static let exactByToken: [String: String] = Dictionary(
        indexedEntries.map { ($0.token, $0.domain) },
        uniquingKeysWith: { first, _ in first }
    )

    /// First word → entries. A word-bounded containment match requires the
    /// token's first word to appear in the input, so candidates shrink from
    /// the whole catalog to a handful.
    private static let entriesByFirstWord: [String: [IndexedEntry]] = {
        var buckets: [String: [IndexedEntry]] = [:]
        for entry in indexedEntries {
            let firstWord = entry.token.split(separator: " ").first.map(String.init) ?? entry.token
            buckets[firstWord, default: []].append(entry)
        }
        return buckets
    }()

    /// First character → entries, for the typo pass. A correction with a
    /// mistyped FIRST letter is rare enough to trade away for never scanning
    /// 832 entries per keystroke.
    private static let entriesByFirstChar: [Character: [IndexedEntry]] = {
        var buckets: [Character: [IndexedEntry]] = [:]
        for entry in indexedEntries {
            guard let first = entry.token.first else { continue }
            buckets[first, default: []].append(entry)
        }
        return buckets
    }()

    private static func computeMatch(normalized: String) -> (token: String, domain: String)? {
        if let exact = exactByToken[normalized] {
            return (normalized, exact)
        }

        // Word-bounded containment, candidates via first-word buckets.
        let padded = " \(normalized) "
        let inputWords = normalized.split(separator: " ").map(String.init)
        var best: (token: String, domain: String)?
        for word in inputWords {
            guard let candidates = entriesByFirstWord[word] else { continue }
            for entry in candidates {
                guard padded.contains(" \(entry.token) ") else { continue }
                // Brands whose names are common English words ("Wise",
                // "Discover", "Cox") only match at the start — real
                // statements lead with the brand ("WISE US INC").
                if firstWordOnlyTokens.contains(entry.token),
                   !normalized.hasPrefix(entry.token) {
                    continue
                }
                if best == nil || entry.token.count > best!.token.count {
                    best = (entry.token, entry.domain)
                }
            }
        }
        if let best { return best }

        guard normalized.count >= 5, let firstChar = normalized.first else { return nil }

        // Typo pass: same first character, length within ±2.
        var bestCorrection: (token: String, domain: String, score: Int)?
        for entry in entriesByFirstChar[firstChar] ?? [] {
            let token = entry.token
            guard abs(normalized.count - token.count) <= 2 else { continue }
            if firstWordOnlyTokens.contains(token),
               !normalized.hasPrefix(String(token.prefix(3))) {
                continue
            }

            let score: Int?
            if normalized.count >= 7,
               token.hasPrefix(normalized),
               token.count - normalized.count <= 2 {
                score = 92 - (token.count - normalized.count)
            } else {
                let limit = max(normalized.count, token.count) >= 8 ? 2 : 1
                let distance = editDistance(normalized, token, maxDistance: limit)
                score = distance <= limit ? 88 - distance : nil
            }

            guard let score else { continue }
            if bestCorrection == nil
                || score > bestCorrection!.score
                || (score == bestCorrection!.score && token.count > bestCorrection!.token.count) {
                bestCorrection = (token, entry.domain, score)
            }
        }

        return bestCorrection.map { ($0.token, $0.domain) }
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

    private static func titleCase(_ token: String) -> String {
        token
            .split(separator: " ")
            .map { word in
                guard let first = word.first else { return "" }
                return first.uppercased() + word.dropFirst()
            }
            .joined(separator: " ")
    }

    // MARK: - Catalog

    /// Lowercased brand token → domain. Extend freely; ordering doesn't
    /// matter (longest contained token wins at lookup).
    static let domains: [String: String] = [
        // Ride & delivery
        "uber eats": "ubereats.com",
        "uber": "uber.com",
        "lyft": "lyft.com",
        "ola": "olacabs.com",
        "rapido": "rapido.bike",
        "doordash": "doordash.com",
        "grubhub": "grubhub.com",
        "swiggy": "swiggy.com",
        "zomato": "zomato.com",
        "zepto": "zeptonow.com",
        "blinkit": "blinkit.com",
        "dunzo": "dunzo.com",
        "bigbasket": "bigbasket.com",
        "instamart": "swiggy.com",

        // Streaming & subscriptions
        "netflix": "netflix.com",
        "spotify": "spotify.com",
        "youtube": "youtube.com",
        "prime video": "primevideo.com",
        "hotstar": "hotstar.com",
        "disney": "disneyplus.com",
        "apple": "apple.com",
        "icloud": "icloud.com",
        "google": "google.com",
        "openai": "openai.com",
        "chatgpt": "openai.com",

        // Shopping
        "amazon": "amazon.com",
        "flipkart": "flipkart.com",
        "myntra": "myntra.com",
        "ajio": "ajio.com",
        "nykaa": "nykaa.com",
        "ikea": "ikea.com",
        "walmart": "walmart.com",
        "target": "target.com",
        "costco": "costco.com",
        "decathlon": "decathlon.com",

        // Food & coffee
        "starbucks": "starbucks.com",
        "mcd": "mcdonalds.com",
        "mcdonald": "mcdonalds.com",
        "domino": "dominos.com",
        "kfc": "kfc.com",
        "burger king": "burgerking.com",
        "subway": "subway.com",
        "chipotle": "chipotle.com",
        "qdoba": "qdoba.com",
        "dunkin": "dunkindonuts.com",
        "trader joe": "traderjoes.com",
        "pizza hut": "pizzahut.com",
        "taco bell": "tacobell.com",
        "wendy": "wendys.com",
        "panera": "panerabread.com",
        "five guys": "fiveguys.com",
        "shake shack": "shakeshack.com",
        "panda express": "pandaexpress.com",
        "popeyes": "popeyes.com",
        "chick fil a": "chick-fil-a.com",
        "in n out": "in-n-out.com",
        "dairy queen": "dairyqueen.com",
        "papa john": "papajohns.com",
        "little caesars": "littlecaesars.com",
        "jimmy john": "jimmyjohns.com",
        "jersey mike": "jerseymikes.com",
        "sweetgreen": "sweetgreen.com",
        "cava": "cava.com",

        // Groceries & retail (US)
        "whole foods": "wholefoodsmarket.com",
        "kroger": "kroger.com",
        "safeway": "safeway.com",
        "aldi": "aldi.us",
        "publix": "publix.com",
        "best buy": "bestbuy.com",
        "home depot": "homedepot.com",
        "lowes": "lowes.com",
        "sephora": "sephora.com",
        "ulta": "ulta.com",
        "nike": "nike.com",
        "adidas": "adidas.com",
        "uniqlo": "uniqlo.com",
        "zara": "zara.com",
        "instacart": "instacart.com",
        "7 eleven": "7-eleven.com",

        // Fuel
        "shell": "shell.com",
        "chevron": "chevron.com",
        "exxon": "exxon.com",

        // Streaming & gaming (US)
        "hulu": "hulu.com",
        "audible": "audible.com",
        "steam": "steampowered.com",
        "playstation": "playstation.com",
        "xbox": "xbox.com",
        "nintendo": "nintendo.com",

        // Fitness & travel (US)
        "planet fitness": "planetfitness.com",
        "delta": "delta.com",
        "southwest": "southwest.com",
        "marriott": "marriott.com",
        "hilton": "hilton.com",
        "expedia": "expedia.com",

        // Payments (US)
        "venmo": "venmo.com",
        "cash app": "cash.app",
        "zelle": "zellepay.com",

        // Payments & finance
        "paytm": "paytm.com",
        "phonepe": "phonepe.com",
        "gpay": "pay.google.com",
        "google pay": "pay.google.com",
        "cred": "cred.club",
        "paypal": "paypal.com",
        "razorpay": "razorpay.com",

        // Travel & transport
        "irctc": "irctc.co.in",
        "makemytrip": "makemytrip.com",
        "airbnb": "airbnb.com",
        "booking.com": "booking.com",
        "indigo": "goindigo.in",
        "air india": "airindia.com",
        "redbus": "redbus.in",

        // Telecom & utilities
        "jio": "jio.com",
        "airtel": "airtel.in",
        "vodafone": "vodafone.in",

        // Pharmacy & health
        "cvs": "cvs.com",
        "walgreens": "walgreens.com",
        "rite aid": "riteaid.com",
        "goodrx": "goodrx.com",
        "pharmeasy": "pharmeasy.in",
        "1mg": "1mg.com",
        "apollo": "apollopharmacy.in",
        "cult": "cult.fit",

        // Remittance & India↔US money (the student lifeline)
        "wise": "wise.com",
        "remitly": "remitly.com",
        "western union": "westernunion.com",
        "xoom": "xoom.com",
        "moneygram": "moneygram.com",
        "revolut": "revolut.com",
        "zolve": "zolve.com",

        // US banks & fintech
        "chase": "chase.com",
        "bank of america": "bankofamerica.com",
        "wells fargo": "wellsfargo.com",
        "citi": "citi.com",
        "discover": "discover.com",
        "american express": "americanexpress.com",
        "amex": "americanexpress.com",
        "capital one": "capitalone.com",
        "sofi": "sofi.com",
        "chime": "chime.com",
        "robinhood": "robinhood.com",
        "coinbase": "coinbase.com",

        // US phone carriers
        "t mobile": "t-mobile.com",
        "tmobile": "t-mobile.com",
        "verizon": "verizon.com",
        "at t": "att.com",
        "mint mobile": "mintmobile.com",
        "cricket wireless": "cricketwireless.com",
        "us mobile": "usmobile.com",
        "visible": "visible.com",

        // Campus food & boba
        "raising cane": "raisingcanes.com",
        "wingstop": "wingstop.com",
        "halal guys": "thehalalguys.com",
        "insomnia cookies": "insomniacookies.com",
        "crumbl": "crumblcookies.com",
        "jack in the box": "jackinthebox.com",
        "whataburger": "whataburger.com",
        "culver": "culvers.com",
        "noodles company": "noodles.com",
        "blaze pizza": "blazepizza.com",
        "mod pizza": "modpizza.com",
        "smoothie king": "smoothieking.com",
        "jamba": "jamba.com",
        "tropical smoothie": "tropicalsmoothiecafe.com",
        "cheesecake factory": "thecheesecakefactory.com",
        "olive garden": "olivegarden.com",
        "ihop": "ihop.com",
        "denny": "dennys.com",
        "applebee": "applebees.com",
        "chili s": "chilis.com",
        "buffalo wild wings": "buffalowildwings.com",
        "dutch bros": "dutchbros.com",
        "peet": "peets.com",
        "tim hortons": "timhortons.com",
        "gong cha": "gong-cha.com",
        "kung fu tea": "kungfutea.com",
        "sharetea": "1992sharetea.com",
        "boba guys": "bobaguys.com",

        // Desi & Asian groceries in the US
        "patel brothers": "patelbros.com",
        "patel bros": "patelbros.com",
        "h mart": "hmart.com",
        "99 ranch": "99ranch.com",
        "india bazaar": "indiabazaar.com",

        // US groceries & big box
        "sam s club": "samsclub.com",
        "wegmans": "wegmans.com",
        "h e b": "heb.com",
        "meijer": "meijer.com",
        "sprouts": "sprouts.com",
        "dollar tree": "dollartree.com",
        "dollar general": "dollargeneral.com",
        "five below": "fivebelow.com",

        // Retail & online shopping
        "temu": "temu.com",
        "shein": "shein.com",
        "aliexpress": "aliexpress.com",
        "ebay": "ebay.com",
        "etsy": "etsy.com",
        "wayfair": "wayfair.com",
        "macy": "macys.com",
        "nordstrom": "nordstrom.com",
        "tj maxx": "tjmaxx.com",
        "tjmaxx": "tjmaxx.com",
        "marshalls": "marshalls.com",
        "ross stores": "rossstores.com",
        "ross dress": "rossstores.com",
        "old navy": "oldnavy.com",
        "forever 21": "forever21.com",
        "urban outfitters": "urbanoutfitters.com",
        "american eagle": "ae.com",
        "lululemon": "lululemon.com",
        "dick s sporting": "dickssportinggoods.com",
        "rei": "rei.com",

        // Study & productivity
        "microsoft": "microsoft.com",
        "adobe": "adobe.com",
        "canva": "canva.com",
        "notion": "notion.so",
        "dropbox": "dropbox.com",
        "github": "github.com",
        "chegg": "chegg.com",
        "coursera": "coursera.org",
        "udemy": "udemy.com",
        "duolingo": "duolingo.com",
        "grammarly": "grammarly.com",
        "quizlet": "quizlet.com",
        "linkedin": "linkedin.com",

        // Transport & travel (US + flights home)
        "amtrak": "amtrak.com",
        "greyhound": "greyhound.com",
        "flixbus": "flixbus.com",
        "megabus": "megabus.com",
        "zipcar": "zipcar.com",
        "enterprise rent": "enterprise.com",
        "hertz": "hertz.com",
        "u haul": "uhaul.com",
        "emirates": "emirates.com",
        "qatar airways": "qatarairways.com",
        "etihad": "etihad.com",
        "lufthansa": "lufthansa.com",
        "british airways": "britishairways.com",
        "american airlines": "aa.com",
        "jetblue": "jetblue.com",
        "alaska airlines": "alaskaair.com",
        "kayak": "kayak.com",
        "hostelworld": "hostelworld.com",

        // Utilities, internet & insurance
        "xfinity": "xfinity.com",
        "comcast": "xfinity.com",
        "spectrum": "spectrum.com",
        "cox": "cox.com",
        "geico": "geico.com",
        "state farm": "statefarm.com",
        "lemonade insurance": "lemonade.com",

        // Streaming & fun (US)
        "peacock": "peacocktv.com",
        "paramount": "paramountplus.com",
        "crunchyroll": "crunchyroll.com",
        "twitch": "twitch.tv",
        "amc": "amctheatres.com",
        "regal": "regmovies.com",
        "cinemark": "cinemark.com",
        "ticketmaster": "ticketmaster.com",
        "stubhub": "stubhub.com",
        "eventbrite": "eventbrite.com",
        "dave buster": "daveandbusters.com",
        "topgolf": "topgolf.com",

        // Fitness (US)
        "la fitness": "lafitness.com",
        "anytime fitness": "anytimefitness.com",
        "crunch fitness": "crunch.com",
        "orangetheory": "orangetheory.com",

        // Shipping & campus errands
        "fedex": "fedex.com",
        "ups store": "theupsstore.com",
        "usps": "usps.com",
        "staples": "staples.com",
        "office depot": "officedepot.com",
        "barnes noble": "barnesandnoble.com",

        // Expanded US food, coffee & restaurants
        "arby": "arbys.com",
        "sonic drive in": "sonicdrivein.com",
        "carl s jr": "carlsjr.com",
        "hardee": "hardees.com",
        "white castle": "whitecastle.com",
        "church s chicken": "churchs.com",
        "zaxby": "zaxbys.com",
        "bojangles": "bojangles.com",
        "el pollo loco": "elpolloloco.com",
        "del taco": "deltaco.com",
        "moe s southwest": "moes.com",
        "potbelly": "potbelly.com",
        "firehouse subs": "firehousesubs.com",
        "schlotzsky": "schlotzskys.com",
        "auntie anne": "auntieannes.com",
        "cinnabon": "cinnabon.com",
        "caribou coffee": "cariboucoffee.com",
        "philz coffee": "philzcoffee.com",
        "biggby coffee": "biggby.com",
        "paris baguette": "parisbaguette.com",
        "pret a manger": "pret.com",
        "nando": "nandos.com",
        "yard house": "yardhouse.com",
        "red robin": "redrobin.com",
        "texas roadhouse": "texasroadhouse.com",
        "longhorn steakhouse": "longhornsteakhouse.com",
        "outback steakhouse": "outback.com",
        "cracker barrel": "crackerbarrel.com",
        "first watch": "firstwatch.com",
        "waffle house": "wafflehouse.com",
        "bob evans": "bobevans.com",
        "portillo": "portillos.com",
        "cook out": "cookout.com",
        "baskin robbins": "baskinrobbins.com",
        "cold stone": "coldstonecreamery.com",
        "menchie": "menchies.com",
        "pinkberry": "pinkberry.com",
        "tiff s treats": "cookiedelivery.com",

        // Expanded groceries, convenience & fuel
        "food lion": "foodlion.com",
        "giant eagle": "gianteagle.com",
        "giant food": "giantfood.com",
        "ralphs": "ralphs.com",
        "vons": "vons.com",
        "jewel osco": "jewelosco.com",
        "winn dixie": "winndixie.com",
        "shoprite": "shoprite.com",
        "stop shop": "stopandshop.com",
        "stop and shop": "stopandshop.com",
        "fresh market": "thefreshmarket.com",
        "fresh thyme": "freshthyme.com",
        "hy vee": "hy-vee.com",
        "piggly wiggly": "pigglywiggly.com",
        "winco": "wincofoods.com",
        "market basket": "shopmarketbasket.com",
        "grocery outlet": "groceryoutlet.com",
        "acme markets": "acmemarkets.com",
        "fry s food": "frysfood.com",
        "king soopers": "kingsoopers.com",
        "qfc": "qfc.com",
        "smith s food": "smithsfoodanddrug.com",
        "circle k": "circlek.com",
        "wawa": "wawa.com",
        "quiktrip": "quiktrip.com",
        "sheetz": "sheetz.com",
        "kum go": "kumandgo.com",
        "casey s": "caseys.com",
        "speedway": "speedway.com",
        "bp": "bp.com",
        "mobil": "mobil.com",
        "valero": "valero.com",
        "marathon": "marathonpetroleum.com",
        "sunoco": "sunoco.com",
        "phillips 66": "phillips66gas.com",
        "76 gas": "76.com",
        "citgo": "citgo.com",
        "murphy usa": "murphyusa.com",

        // Expanded retail, apparel, home & electronics
        "puma": "puma.com",
        "new balance": "newbalance.com",
        "under armour": "underarmour.com",
        "asics": "asics.com",
        "vans": "vans.com",
        "converse": "converse.com",
        "reebok": "reebok.com",
        "h m": "hm.com",
        "gap": "gap.com",
        "banana republic": "bananarepublic.gap.com",
        "abercrombie": "abercrombie.com",
        "hollister": "hollisterco.com",
        "victoria s secret": "victoriassecret.com",
        "bath body works": "bathandbodyworks.com",
        "coach": "coach.com",
        "michael kors": "michaelkors.com",
        "levi": "levi.com",
        "columbia sportswear": "columbia.com",
        "patagonia": "patagonia.com",
        "north face": "thenorthface.com",
        "ll bean": "llbean.com",
        "lands end": "landsend.com",
        "skechers": "skechers.com",
        "foot locker": "footlocker.com",
        "finish line": "finishline.com",
        "snipes": "snipesusa.com",
        "academy sports": "academy.com",
        "bass pro": "basspro.com",
        "cabela": "cabelas.com",
        "harbor freight": "harborfreight.com",
        "ace hardware": "acehardware.com",
        "menards": "menards.com",
        "tractor supply": "tractorsupply.com",
        "container store": "containerstore.com",
        "crate barrel": "crateandbarrel.com",
        "west elm": "westelm.com",
        "pottery barn": "potterybarn.com",
        "cb2": "cb2.com",
        "world market": "worldmarket.com",
        "homegoods": "homegoods.com",
        "burlington": "burlington.com",
        "jcpenney": "jcpenney.com",
        "kohl": "kohls.com",
        "saks": "saksfifthavenue.com",
        "neiman marcus": "neimanmarcus.com",
        "bloomingdale": "bloomingdales.com",
        "micro center": "microcenter.com",
        "newegg": "newegg.com",
        "b h photo": "bhphotovideo.com",
        "gamestop": "gamestop.com",
        "samsung": "samsung.com",
        "lenovo": "lenovo.com",
        "dell": "dell.com",
        "hp": "hp.com",
        "sony": "sony.com",
        "anker": "anker.com",
        "back market": "backmarket.com",
        "ifixit": "ifixit.com",
        "monoprice": "monoprice.com",

        // Expanded travel, lodging & car rentals
        "united airlines": "united.com",
        "spirit airlines": "spirit.com",
        "frontier airlines": "flyfrontier.com",
        "sun country": "suncountry.com",
        "hawaiian airlines": "hawaiianairlines.com",
        "air canada": "aircanada.com",
        "westjet": "westjet.com",
        "turkish airlines": "turkishairlines.com",
        "singapore airlines": "singaporeair.com",
        "cathay pacific": "cathaypacific.com",
        "klm": "klm.com",
        "air france": "airfrance.com",
        "japan airlines": "jal.co.jp",
        "swiss airlines": "swiss.com",
        "aer lingus": "aerlingus.com",
        "ryanair": "ryanair.com",
        "easyjet": "easyjet.com",
        "hyatt": "hyatt.com",
        "ihg": "ihg.com",
        "holiday inn": "ihg.com",
        "hampton inn": "hilton.com",
        "comfort inn": "choicehotels.com",
        "wyndham": "wyndhamhotels.com",
        "motel 6": "motel6.com",
        "best western": "bestwestern.com",
        "red roof": "redroof.com",
        "la quinta": "wyndhamhotels.com",
        "sonesta": "sonesta.com",
        "omni hotels": "omnihotels.com",
        "avis": "avis.com",
        "budget car": "budget.com",
        "national car": "nationalcar.com",
        "alamo": "alamo.com",
        "turo": "turo.com",

        // Expanded finance, payments & tax
        "fidelity": "fidelity.com",
        "vanguard": "vanguard.com",
        "charles schwab": "schwab.com",
        "schwab": "schwab.com",
        "wealthfront": "wealthfront.com",
        "betterment": "betterment.com",
        "affirm": "affirm.com",
        "klarna": "klarna.com",
        "afterpay": "afterpay.com",
        "stripe": "stripe.com",
        "square up": "squareup.com",
        "toast tab": "toasttab.com",
        "shopify": "shopify.com",
        "shop pay": "shop.app",
        "plaid": "plaid.com",
        "intuit": "intuit.com",
        "turbo tax": "turbotax.intuit.com",
        "quickbooks": "quickbooks.intuit.com",
        "credit karma": "creditkarma.com",
        "nerdwallet": "nerdwallet.com",
        "etrade": "etrade.com",
        "webull": "webull.com",
        "cashfree": "cashfree.com",

        // Expanded utilities, phone, insurance & health
        "boost mobile": "boostmobile.com",
        "metro by t mobile": "metrobyt-mobile.com",
        "straight talk": "straighttalk.com",
        "consumer cellular": "consumercellular.com",
        "google fi": "fi.google.com",
        "duke energy": "duke-energy.com",
        "pg e": "pge.com",
        "con edison": "coned.com",
        "national grid": "nationalgridus.com",
        "southern california edison": "sce.com",
        "dte energy": "dteenergy.com",
        "dominion energy": "dominionenergy.com",
        "florida power light": "fpl.com",
        "progressive": "progressive.com",
        "allstate": "allstate.com",
        "farmers insurance": "farmers.com",
        "liberty mutual": "libertymutual.com",
        "nationwide insurance": "nationwide.com",
        "one medical": "onemedical.com",
        "quest diagnostics": "questdiagnostics.com",
        "labcorp": "labcorp.com",
        "kaiser permanente": "kp.org",
        "unitedhealthcare": "uhc.com",
        "aetna": "aetna.com",
        "cigna": "cigna.com",
        "blue cross": "bcbs.com",
        "humana": "humana.com",
        "planned parenthood": "plannedparenthood.org",
        "zocdoc": "zocdoc.com",
        "teladoc": "teladoc.com",
        "betterhelp": "betterhelp.com",
        "headspace": "headspace.com",
        "calm": "calm.com",
        "peloton": "onepeloton.com",

        // Expanded streaming, software, gaming & education
        "hbo max": "max.com",
        "discovery plus": "discoveryplus.com",
        "espn plus": "espn.com",
        "sling tv": "sling.com",
        "fubo": "fubo.tv",
        "pandora": "pandora.com",
        "soundcloud": "soundcloud.com",
        "tidal": "tidal.com",
        "deezer": "deezer.com",
        "patreon": "patreon.com",
        "substack": "substack.com",
        "medium": "medium.com",
        "figma": "figma.com",
        "zoom": "zoom.us",
        "slack": "slack.com",
        "linear": "linear.app",
        "cursor": "cursor.com",
        "replit": "replit.com",
        "vercel": "vercel.com",
        "render": "render.com",
        "heroku": "heroku.com",
        "digitalocean": "digitalocean.com",
        "aws": "aws.amazon.com",
        "amazon web services": "aws.amazon.com",
        "google cloud": "cloud.google.com",
        "cloudflare": "cloudflare.com",
        "namecheap": "namecheap.com",
        "godaddy": "godaddy.com",
        "epic games": "epicgames.com",
        "riot games": "riotgames.com",
        "blizzard": "blizzard.com",
        "roblox": "roblox.com",
        "ea games": "ea.com",
        "electronic arts": "ea.com",
        "minecraft": "minecraft.net",
        "discord": "discord.com",
        "humble bundle": "humblebundle.com",
        "gog": "gog.com",
        "edx": "edx.org",
        "khan academy": "khanacademy.org",
        "skillshare": "skillshare.com",
        "brilliant": "brilliant.org",
        "leetcode": "leetcode.com",
        "datacamp": "datacamp.com",
        "codecademy": "codecademy.com",
        "pluralsight": "pluralsight.com",
        "masterclass": "masterclass.com",
        "headway": "makeheadway.com",

        // Expanded India shopping, food, finance, travel & errands
        "jiomart": "jiomart.com",
        "dmart": "dmart.in",
        "reliance digital": "reliancedigital.in",
        "croma": "croma.com",
        "tatacliq": "tatacliq.com",
        "lenskart": "lenskart.com",
        "firstcry": "firstcry.com",
        "bookmyshow": "bookmyshow.com",
        "pvr": "pvrcinemas.com",
        "inox": "inoxmovies.com",
        "licious": "licious.in",
        "freshmenu": "freshmenu.com",
        "faasos": "faasos.com",
        "eatsure": "eatsure.com",
        "box8": "box8.in",
        "chaayos": "chaayos.com",
        "blue tokai": "bluetokaicoffee.com",
        "third wave coffee": "thirdwavecoffee.in",
        "barbeque nation": "barbequenation.com",
        "wow momo": "wowmomo.com",
        "biryani by kilo": "biryanibykilo.com",
        "cafe coffee day": "cafecoffeeday.com",
        "ccd": "cafecoffeeday.com",
        "chaipoint": "chaipoint.com",
        "hdfc": "hdfcbank.com",
        "icici": "icicibank.com",
        "axis bank": "axisbank.com",
        "sbi": "sbi.co.in",
        "kotak": "kotak.com",
        "groww": "groww.in",
        "zerodha": "zerodha.com",
        "upstox": "upstox.com",
        "navi": "navi.com",
        "cleartrip": "cleartrip.com",
        "yatra": "yatra.com",
        "ixigo": "ixigo.com",
        "goibibo": "goibibo.com",
        "akasa air": "akasaair.com",
        "spicejet": "spicejet.com",
        "vistara": "airvistara.com",
        "porter": "porter.in",
        "delhivery": "delhivery.com",
        "blue dart": "bluedart.com",
        "ekart": "ekartlogistics.com",
        "urban company": "urbancompany.com",
        "nobroker": "nobroker.in",
        "magicbricks": "magicbricks.com",
        "housing com": "housing.com",
        "apollo 24 7": "apollo247.com",
        "netmeds": "netmeds.com",

        // India brand expansion: food, grocery, fashion, electronics, finance, travel
        "amul": "amul.com",
        "mother dairy": "motherdairy.com",
        "britannia": "britannia.co.in",
        "parle": "parleproducts.com",
        "haldiram": "haldirams.com",
        "bikaji": "bikaji.com",
        "balaji wafers": "balajiwafers.com",
        "vadilal": "vadilalgroup.com",
        "havmor": "havmor.com",
        "naturals ice cream": "naturalicecreams.in",
        "kwality walls": "kwalitywalls.in",
        "epigamia": "epigamia.com",
        "id fresh": "idfreshfood.com",
        "mtr foods": "mtrfoods.com",
        "aashirvaad": "aashirvaad.com",
        "tata consumer": "tataconsumer.com",
        "tata tea": "tatatea.com",
        "barista": "barista.co.in",
        "bikanervala": "bikanervala.com",
        "sagar ratna": "sagarratna.in",
        "saravana bhavan": "saravanabhavan.com",
        "paradise biryani": "paradisefoodcourt.in",
        "behrouz biryani": "behrouzbiryani.com",
        "oven story": "ovenstory.in",
        "theobroma": "theobroma.in",
        "monginis": "monginis.net",
        "eatfit": "eatfit.in",
        "fresh to home": "freshtohome.com",
        "slay coffee": "slay.coffee",
        "star bazaar": "starbazaarindia.com",
        "nature s basket": "naturesbasket.co.in",
        "more retail": "morestore.com",
        "spencer s": "spencers.in",
        "vishal mega mart": "myvishal.com",
        "big bazaar": "bigbazaar.com",
        "zudio": "zudio.com",
        "westside": "westside.com",
        "lifestyle stores": "lifestylestores.com",
        "shoppers stop": "shoppersstop.com",
        "pantaloons": "pantaloons.com",
        "max fashion": "maxfashion.in",
        "reliance trends": "reliancetrends.com",
        "fabindia": "fabindia.com",
        "manyavar": "manyavar.com",
        "biba": "biba.in",
        "bata": "bata.com",
        "metro shoes": "metroshoes.com",
        "woodland": "woodlandworldwide.com",
        "red chief": "redchief.in",
        "liberty shoes": "libertyshoes.com",
        "titan": "titan.co.in",
        "tanishq": "tanishq.co.in",
        "caratlane": "caratlane.com",
        "malabar gold": "malabargoldanddiamonds.com",
        "kalyan jewellers": "kalyanjewellers.net",
        "pepperfry": "pepperfry.com",
        "urban ladder": "urbanladder.com",
        "wakefit": "wakefit.co",
        "boat": "boat-lifestyle.com",
        "noise": "gonoise.com",
        "fire boltt": "fireboltt.com",
        "oneplus": "oneplus.com",
        "vivo": "vivo.com",
        "oppo": "oppo.com",
        "xiaomi": "mi.com",
        "realme": "realme.com",
        "vijay sales": "vijaysales.com",
        "sangeetha mobiles": "sangeethamobiles.com",
        "poorvika": "poorvika.com",
        "meesho": "meesho.com",
        "shopclues": "shopclues.com",
        "snapdeal": "snapdeal.com",
        "purplle": "purplle.com",
        "mamaearth": "mamaearth.in",
        "wow skin": "buywow.in",
        "sugar cosmetics": "sugarcosmetics.com",
        "minimalist": "beminimalist.co",
        "myglamm": "myglamm.com",
        "plum goodness": "plumgoodness.com",
        "mcaffeine": "mcaffeine.com",
        "mobikwik": "mobikwik.com",
        "freecharge": "freecharge.in",
        "bharatpe": "bharatpe.com",
        "payu": "payu.in",
        "pine labs": "pinelabs.com",
        "acko": "acko.com",
        "policybazaar": "policybazaar.com",
        "paisabazaar": "paisabazaar.com",
        "angel one": "angelone.in",
        "5paisa": "5paisa.com",
        "fi money": "fi.money",
        "jupiter": "jupiter.money",
        "slice": "sliceit.com",
        "idfc first bank": "idfcfirstbank.com",
        "yes bank": "yesbank.in",
        "indusind": "indusind.com",
        "federal bank": "federalbank.co.in",
        "rbl bank": "rblbank.com",
        "bandhan bank": "bandhanbank.com",
        "canara bank": "canarabank.com",
        "pnb": "pnbindia.in",
        "bank of baroda": "bankofbaroda.in",
        "bob": "bankofbaroda.in",
        "easemytrip": "easemytrip.com",
        "ease my trip": "easemytrip.com",
        "oyo": "oyorooms.com",
        "treebo": "treebo.com",
        "fabhotels": "fabhotels.com",
        "lemon tree": "lemontreehotels.com",
        "taj hotels": "tajhotels.com",
        "ginger hotels": "gingerhotels.com",
        "savaari": "savaari.com",
        "abhibus": "abhibus.com",
        "namma yatri": "nammayatri.in",
        "bsnl": "bsnl.co.in",
        "act fibernet": "actcorp.in",
        "hathway": "hathway.com",
        "tata play": "tataplay.com",
        "dish tv": "dishtv.in",
        "d2h": "d2h.com",
        "sonyliv": "sonyliv.com",
        "zee5": "zee5.com",
        "aha": "aha.video",
        "jiosaavn": "jiosaavn.com",
        "gaana": "gaana.com",
        "wynk": "wynk.in",
        "practo": "practo.com",
        "mfine": "mfine.co",
        "healthifyme": "healthifyme.com",
        "fittr": "fittr.com",

        // USA brand expansion: food, retail, apparel, mobility, banking, health
        "birkenstock": "birkenstock.com",
        "crocs": "crocs.com",
        "hoka": "hoka.com",
        "brooks running": "brooksrunning.com",
        "on running": "on.com",
        "allbirds": "allbirds.com",
        "ugg": "ugg.com",
        "dr martens": "drmartens.com",
        "timberland": "timberland.com",
        "clarks": "clarks.com",
        "steve madden": "stevemadden.com",
        "dsw": "dsw.com",
        "famous footwear": "famousfootwear.com",
        "alo yoga": "aloyoga.com",
        "gymshark": "gymshark.com",
        "fashion nova": "fashionnova.com",
        "asos": "asos.com",
        "thredup": "thredup.com",
        "poshmark": "poshmark.com",
        "stockx": "stockx.com",
        "goat": "goat.com",
        "blue bottle": "bluebottlecoffee.com",
        "coffee bean": "coffeebean.com",
        "scooter s coffee": "scooterscoffee.com",
        "black rifle coffee": "blackriflecoffee.com",
        "krispy kreme": "krispykreme.com",
        "einstein bros": "einsteinbros.com",
        "bonchon": "bonchon.com",
        "mendocino farms": "mendocinofarms.com",
        "tender greens": "tendergreens.com",
        "just salad": "justsalad.com",
        "honeygrow": "honeygrow.com",
        "bj s restaurant": "bjsrestaurants.com",
        "pf chang": "pfchangs.com",
        "benihana": "benihana.com",
        "fogo de chao": "fogodechao.com",
        "freshdirect": "freshdirect.com",
        "thrive market": "thrivemarket.com",
        "misfits market": "misfitsmarket.com",
        "gopuff": "gopuff.com",
        "albertsons": "albertsons.com",
        "fred meyer": "fredmeyer.com",
        "food 4 less": "food4less.com",
        "at home": "athome.com",
        "hobby lobby": "hobbylobby.com",
        "michaels": "michaels.com",
        "joann": "joann.com",
        "glossier": "glossier.com",
        "rare beauty": "rarebeauty.com",
        "fenty beauty": "fentybeauty.com",
        "elf cosmetics": "elfcosmetics.com",
        "colourpop": "colourpop.com",
        "morphe": "morphe.com",
        "lush": "lush.com",
        "kiehls": "kiehls.com",
        "the ordinary": "theordinary.com",
        "brooklinen": "brooklinen.com",
        "parachute home": "parachutehome.com",
        "casper": "casper.com",
        "purple mattress": "purple.com",
        "tuft needle": "tuftandneedle.com",
        "ring": "ring.com",
        "wyze": "wyze.com",
        "roku": "roku.com",
        "sonos": "sonos.com",
        "bose": "bose.com",
        "dyson": "dyson.com",
        "roomba": "irobot.com",
        "lime": "li.me",
        "bird": "bird.co",
        "spin": "spin.app",
        "citibike": "citibikenyc.com",
        "divvy": "divvybikes.com",
        "bay wheels": "baywheels.com",
        "spothero": "spothero.com",
        "parkmobile": "parkmobile.io",
        "parkwhiz": "parkwhiz.com",
        "gasbuddy": "gasbuddy.com",
        "navy federal": "navyfederal.org",
        "us bank": "usbank.com",
        "pnc": "pnc.com",
        "td bank": "td.com",
        "ally": "ally.com",
        "barclays": "barclaysus.com",
        "synchrony": "synchrony.com",
        "marcus": "marcus.com",
        "acorns": "acorns.com",
        "stash": "stash.com",
        "equinox": "equinox.com",
        "lifetime fitness": "lifetime.life",
        "classpass": "classpass.com",
        "24 hour fitness": "24hourfitness.com",
        "f45": "f45training.com",
        "solidcore": "solidcore.co",
        "barry s": "barrys.com",
        "hims": "hims.com",
        "ro": "ro.co",
        "nurx": "nurx.com",
        "fandango": "fandango.com",
        "seatgeek": "seatgeek.com",
        "axs": "axs.com",
        "vivid seats": "vividseats.com",
        "mlb": "mlb.com",
        "nba": "nba.com",
        "nfl": "nfl.com",
        "fanatics": "fanatics.com"
    ]

    private static let displayNames: [String: String] = [
        "7 eleven": "7-Eleven",
        "99 ranch": "99 Ranch",
        "at t": "AT&T",
        "act fibernet": "ACT Fibernet",
        "aha": "Aha",
        "amul": "Amul",
        "axs": "AXS",
        "aws": "AWS",
        "bj s restaurant": "BJ's Restaurant",
        "bob": "Bank of Baroda",
        "bsnl": "BSNL",
        "ccd": "Cafe Coffee Day",
        "cvs": "CVS",
        "d2h": "D2H",
        "dmart": "DMart",
        "dr martens": "Dr. Martens",
        "dsw": "DSW",
        "ea games": "EA Games",
        "elf cosmetics": "e.l.f. Cosmetics",
        "f45": "F45",
        "fi money": "Fi Money",
        "gog": "GOG",
        "h e b": "H-E-B",
        "h mart": "H Mart",
        "hoka": "HOKA",
        "id fresh": "iD Fresh",
        "idfc first bank": "IDFC FIRST Bank",
        "ihop": "IHOP",
        "jiosaavn": "JioSaavn",
        "kfc": "KFC",
        "mtr foods": "MTR Foods",
        "mcd": "McDonald's",
        "mcdonald": "McDonald's",
        "mfine": "MFine",
        "mlb": "MLB",
        "nba": "NBA",
        "nfl": "NFL",
        "oyo": "OYO",
        "papa john": "Papa Johns",
        "pf chang": "P.F. Chang's",
        "pnb": "PNB",
        "pvr": "PVR",
        "qdoba": "Qdoba",
        "rbl bank": "RBL Bank",
        "ro": "Ro",
        "sbi": "SBI",
        "sonyliv": "SonyLIV",
        "tj maxx": "TJ Maxx",
        "tjmaxx": "TJ Maxx",
        "t mobile": "T-Mobile",
        "td bank": "TD Bank",
        "tmobile": "T-Mobile",
        "u haul": "U-Haul",
        "ugg": "UGG",
        "us bank": "U.S. Bank",
        "ups store": "UPS Store",
        "us mobile": "US Mobile",
        "usps": "USPS",
        "zee5": "ZEE5"
    ]

    private static let categoryHints: [String: String] = {
        var hints: [String: String] = [:]

        func add(_ category: String, _ tokens: [String]) {
            for token in tokens {
                hints[normalize(token)] = category
            }
        }

        add("food", [
            "uber eats", "doordash", "grubhub", "swiggy", "zomato", "zepto",
            "blinkit", "dunzo", "bigbasket", "instamart", "starbucks",
            "mcd", "mcdonald", "domino", "kfc", "burger king", "subway", "chipotle",
            "qdoba", "dunkin", "trader joe", "pizza hut", "taco bell",
            "wendy", "panera", "five guys", "shake shack", "panda express",
            "popeyes", "chick fil a", "in n out", "dairy queen", "papa john",
            "little caesars", "jimmy john", "jersey mike", "sweetgreen",
            "cava", "whole foods", "kroger", "safeway", "aldi", "publix",
            "instacart", "7 eleven", "raising cane", "wingstop",
            "halal guys", "insomnia cookies", "crumbl", "jack in the box",
            "whataburger", "culver", "noodles company", "blaze pizza",
            "mod pizza", "smoothie king", "jamba", "tropical smoothie",
            "cheesecake factory", "olive garden", "ihop", "denny",
            "applebee", "chili s", "buffalo wild wings", "dutch bros",
            "peet", "tim hortons", "gong cha", "kung fu tea", "sharetea",
            "boba guys", "patel brothers", "patel bros", "h mart",
            "99 ranch", "india bazaar", "sam s club", "wegmans", "h e b",
            "meijer", "sprouts", "arby", "sonic drive in", "carl s jr",
            "hardee", "white castle", "church s chicken", "zaxby",
            "bojangles", "el pollo loco", "del taco", "moe s southwest",
            "potbelly", "firehouse subs", "schlotzsky", "auntie anne",
            "cinnabon", "caribou coffee", "krispy kreme", "jiomart",
            "dmart", "licious", "freshmenu", "faasos", "eatsure", "box8",
            "chaayos", "blue tokai", "third wave coffee", "barbeque nation",
            "wow momo", "biryani by kilo", "cafe coffee day", "ccd",
            "chaipoint", "amul", "mother dairy", "britannia", "parle",
            "haldiram", "bikaji", "balaji wafers", "vadilal", "havmor",
            "naturals ice cream", "kwality walls", "epigamia", "id fresh",
            "mtr foods", "aashirvaad", "tata consumer", "tata tea", "barista",
            "bikanervala", "sagar ratna", "saravana bhavan", "paradise biryani",
            "behrouz biryani", "oven story", "theobroma", "monginis", "eatfit",
            "fresh to home", "slay coffee", "star bazaar", "nature s basket",
            "more retail", "spencer s", "blue bottle", "coffee bean",
            "scooter s coffee", "black rifle coffee", "einstein bros", "bonchon",
            "mendocino farms", "tender greens", "just salad", "honeygrow",
            "bj s restaurant", "pf chang", "benihana", "fogo de chao",
            "freshdirect", "thrive market", "misfits market", "gopuff",
            "albertsons", "fred meyer", "food 4 less"
        ])

        add("transport", [
            "uber", "lyft", "ola", "rapido", "shell", "chevron", "exxon",
            "irctc", "makemytrip", "airbnb", "booking.com", "indigo",
            "air india", "redbus", "delta", "southwest", "marriott",
            "hilton", "expedia", "amtrak", "greyhound", "flixbus",
            "megabus", "zipcar", "enterprise rent", "hertz", "u haul",
            "emirates", "qatar airways", "etihad", "lufthansa",
            "british airways", "american airlines", "jetblue",
            "alaska airlines", "kayak", "hostelworld", "cleartrip", "yatra",
            "ixigo", "goibibo", "akasa air", "spicejet", "vistara",
            "porter", "easemytrip", "ease my trip", "oyo", "treebo",
            "fabhotels", "lemon tree", "taj hotels", "ginger hotels", "savaari",
            "abhibus", "namma yatri", "lime", "bird", "spin", "citibike",
            "divvy", "bay wheels", "spothero", "parkmobile", "parkwhiz",
            "gasbuddy"
        ])

        add("shopping", [
            "amazon", "flipkart", "myntra", "ajio", "nykaa", "ikea",
            "walmart", "target", "costco", "decathlon", "best buy",
            "home depot", "lowes", "sephora", "ulta", "nike", "adidas",
            "uniqlo", "zara", "dollar tree", "dollar general", "five below",
            "temu", "shein", "aliexpress", "ebay", "etsy", "wayfair",
            "macy", "nordstrom", "tj maxx", "tjmaxx", "marshalls",
            "ross stores", "ross dress", "old navy", "forever 21",
            "urban outfitters", "american eagle", "lululemon",
            "dick s sporting", "rei", "fedex", "ups store", "usps",
            "staples", "office depot", "reliance digital", "croma",
            "tatacliq", "lenskart", "firstcry", "vishal mega mart",
            "big bazaar", "zudio", "westside", "lifestyle stores",
            "shoppers stop", "pantaloons", "max fashion", "reliance trends",
            "fabindia", "manyavar", "biba", "bata", "metro shoes", "woodland",
            "red chief", "liberty shoes", "titan", "tanishq", "caratlane",
            "malabar gold", "kalyan jewellers", "pepperfry", "urban ladder",
            "wakefit", "boat", "noise", "fire boltt", "oneplus", "vivo",
            "oppo", "xiaomi", "realme", "vijay sales", "sangeetha mobiles",
            "poorvika", "meesho", "shopclues", "snapdeal", "purplle",
            "mamaearth", "wow skin", "sugar cosmetics", "minimalist",
            "myglamm", "plum goodness", "mcaffeine", "birkenstock", "crocs",
            "hoka", "brooks running", "on running", "allbirds", "ugg",
            "dr martens", "timberland", "clarks", "steve madden", "dsw",
            "famous footwear", "alo yoga", "gymshark", "fashion nova", "asos",
            "thredup", "poshmark", "stockx", "goat", "at home", "hobby lobby",
            "michaels", "joann", "glossier", "rare beauty", "fenty beauty",
            "elf cosmetics", "colourpop", "morphe", "lush", "kiehls",
            "the ordinary", "brooklinen", "parachute home", "casper",
            "purple mattress", "tuft needle", "ring", "wyze", "roku", "sonos",
            "bose", "dyson", "roomba", "fanatics"
        ])

        add("subscription", [
            "netflix", "spotify", "youtube", "prime video", "hotstar",
            "disney", "icloud", "openai", "chatgpt", "hulu", "audible",
            "peacock", "paramount", "crunchyroll", "aws",
            "amazon web services", "google cloud", "cloudflare", "namecheap",
            "godaddy", "notion", "dropbox", "github", "canva", "microsoft",
            "adobe", "sonyliv", "zee5", "aha", "jiosaavn", "gaana", "wynk"
        ])

        add("entertainment", [
            "steam", "playstation", "xbox", "nintendo", "twitch", "amc",
            "regal", "cinemark", "ticketmaster", "stubhub", "eventbrite",
            "dave buster", "topgolf", "epic games", "riot games", "blizzard",
            "roblox", "ea games", "electronic arts", "minecraft", "discord",
            "humble bundle", "gog", "bookmyshow", "pvr", "inox", "fandango",
            "seatgeek", "axs", "vivid seats", "mlb", "nba", "nfl"
        ])

        add("education", [
            "chegg", "coursera", "udemy", "duolingo", "grammarly",
            "quizlet", "linkedin", "barnes noble", "edx", "khan academy",
            "skillshare", "brilliant", "leetcode", "datacamp", "codecademy",
            "pluralsight", "masterclass", "headway"
        ])

        add("health", [
            "cvs", "walgreens", "rite aid", "goodrx", "pharmeasy", "1mg",
            "apollo", "apollo 24 7", "netmeds", "cult", "planet fitness",
            "la fitness", "anytime fitness", "crunch fitness", "orangetheory",
            "practo", "mfine", "healthifyme", "fittr", "hims", "ro", "nurx",
            "equinox", "lifetime fitness", "classpass", "24 hour fitness",
            "f45", "solidcore", "barry s"
        ])

        add("utilities", [
            "jio", "airtel", "vodafone", "t mobile", "tmobile", "verizon",
            "at t", "mint mobile", "cricket wireless", "us mobile", "visible",
            "xfinity", "comcast", "spectrum", "cox", "geico", "state farm",
            "lemonade insurance", "delhivery", "blue dart", "ekart",
            "urban company", "nobroker", "magicbricks", "housing com",
            "bsnl", "act fibernet", "hathway", "tata play", "dish tv", "d2h",
            "acko", "policybazaar"
        ])

        return hints
    }()
}
