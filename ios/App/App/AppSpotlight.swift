import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

// MARK: - Spotlight indexing
//
// "Qudoba" typed into iOS search should land on SpendWise's merchant page;
// a trip's name should open the group. We index the two things users
// remember BY NAME — merchants and groups — and re-index wholesale on each
// refresh (small sets, so replace-all beats bookkeeping).
enum SpendWiseSpotlight {
    private static let merchantDomain = "com.spendwise.merchants"
    private static let groupDomain = "com.spendwise.groups"

    static func reindex(merchants: [String], groups: [(id: String, name: String)]) {
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [merchantDomain, groupDomain]) { _ in
            var items: [CSSearchableItem] = []

            for merchant in Set(merchants).prefix(200) {
                let attributes = CSSearchableItemAttributeSet(contentType: .item)
                attributes.title = merchant
                attributes.contentDescription = "Your spending at \(merchant) in SpendWise"
                items.append(CSSearchableItem(
                    uniqueIdentifier: "merchant:\(merchant)",
                    domainIdentifier: merchantDomain,
                    attributeSet: attributes
                ))
            }

            for group in groups {
                let attributes = CSSearchableItemAttributeSet(contentType: .item)
                attributes.title = group.name
                attributes.contentDescription = "Shared expenses group in SpendWise"
                items.append(CSSearchableItem(
                    uniqueIdentifier: "group:\(group.id)",
                    domainIdentifier: groupDomain,
                    attributeSet: attributes
                ))
            }

            index.indexSearchableItems(items, completionHandler: nil)
        }
    }

    /// Maps a tapped Spotlight result to the app's navigation channel.
    static func destination(for userActivity: NSUserActivity) -> String? {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else {
            return nil
        }
        return identifier   // already "merchant:<name>" / "group:<id>"
    }
}
