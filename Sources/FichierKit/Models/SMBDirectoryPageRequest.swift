import Foundation

/// Pagination and sorting parameters for an SMB directory page request.
public struct SMBDirectoryPageRequest: Sendable, Equatable {
    public let cursor: String?
    public let pageSize: Int
    public let sortKey: MediaSortKey
    public let sortOrder: MediaSortOrder

    public init(
        cursor: String? = nil,
        pageSize: Int,
        sortKey: MediaSortKey,
        sortOrder: MediaSortOrder
    ) {
        self.cursor = cursor
        self.pageSize = pageSize
        self.sortKey = sortKey
        self.sortOrder = sortOrder
    }
}
