#if canImport(SwiftUI)
import SwiftUI

// MARK: - MerchantLogoView
//
// Shows the real brand logo for known merchants (Uber, Netflix, Swiggy, …)
// and falls back to the standard CategoryIconView for everything else — so
// rows gain brand recognition without ever losing information.
//
// Design notes:
//   - Logos sit on a near-white chip: favicons assume light backgrounds
//     (Uber's is black), so a dark-glass chip would swallow half of them.
//   - The category icon renders during load and on failure; offline the
//     screen looks exactly like it does today.
//   - Honors the "Merchant logos" toggle in Settings via AppStorage.

public struct MerchantLogoView: View {
    public static let preferenceKey = "appearance.showMerchantLogos"

    @AppStorage(MerchantLogoView.preferenceKey) private var showLogos = true

    private let merchant: String
    private let category: String
    private let size: CGFloat

    public init(merchant: String, category: String, size: CGFloat) {
        self.merchant = merchant
        self.category = category
        self.size = size
    }

    public var body: some View {
        let info = CategoryIcon.info(for: category)
        let identity = MerchantIdentityResolver.identity(forMerchant: merchant, category: category)
        if showLogos, let url = identity?.logoURL {
            CachedImage(url: url, targetSize: size) { image in
                SpendWiseIconContainer(size: size, accent: info.color, style: .brandLogo) {
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(width: size * 0.56, height: size * 0.56)
                }
            } placeholder: {
                // Loading or failed → identical to the logo-less app.
                CategoryIconView(category: category, size: size)
            }
            .accessibilityHidden(true)
        } else {
            CategoryIconView(category: category, size: size)
        }
    }
}
#endif
