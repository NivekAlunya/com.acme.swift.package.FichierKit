import CoreGraphics

struct SMBVideoThumbnailRequest: Sendable {
    let share: String
    let path: String
    let fileName: String
    let fileSize: Int64
    let maxDimension: CGFloat
    let cacheKey: String
    let itemID: String?
    let sourceItem: MediaSourceItem?
}
