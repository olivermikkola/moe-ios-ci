import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import MoEKit

/// Library pages become searchable from the iOS Home Screen. A result opens
/// `moe://page/<id>`, so the app lands on the same page it indexed.
@MainActor
enum Spotlight {
    private static let domain = "moe.pages"
    private static var lastUpdate: Task<Void, Never>?

    static func index(pages: [Page]) {
        let items = pages.filter { !$0.isDeleted }.map { page -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = page.title
            attributes.contentDescription = page.plainText
            attributes.keywords = ["MoE", "Stillroom", page.space]
            return CSSearchableItem(
                uniqueIdentifier: "page:\(page.id)",
                domainIdentifier: domain,
                attributeSet: attributes
            )
        }
        let previousUpdate = lastUpdate
        lastUpdate = Task {
            await previousUpdate?.value
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            if !items.isEmpty {
                try? await index.indexSearchableItems(items)
            }
        }
    }

    static func pageID(from activity: NSUserActivity) -> String? {
        guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return nil }
        let prefix = "page:"
        guard identifier.hasPrefix(prefix) else { return nil }
        return String(identifier.dropFirst(prefix.count))
    }
}
