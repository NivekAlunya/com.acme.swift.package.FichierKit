import Foundation

struct ItemComparisonContext: Sendable {
    let lhs: MediaSourceItem
    let rhs: MediaSourceItem
    let nameCompare: ComparisonResult
    let order: MediaSortOrder
}
