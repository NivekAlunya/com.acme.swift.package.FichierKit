//
//  MediaSourceItemSortComparator.swift
//  FichierKit
//
//

import Foundation

/// Deterministic folder-first comparator and sorter for `MediaSourceItem` collections.
public enum MediaSourceItemSortComparator: Sendable {
    /// Orders folders before files, sorting both groups according to `sortKey` and `sortOrder`.
    public static func sortFoldersFirst(
        _ items: [MediaSourceItem],
        sortBy sortKey: MediaSortKey,
        order sortOrder: MediaSortOrder,
        detailResolver: ((String) -> (resolution: Int?, duration: Double?))? = nil
    ) -> [MediaSourceItem] {
        var folders: [MediaSourceItem] = []
        var files: [MediaSourceItem] = []
        folders.reserveCapacity(items.count / 4)
        files.reserveCapacity(items.count)

        for item in items {
            if item.type == .folder {
                folders.append(item)
            } else {
                files.append(item)
            }
        }

        folders.sort { areInIncreasingOrder($0, $1, sortBy: sortKey, order: sortOrder, detailResolver: detailResolver) }
        files.sort { areInIncreasingOrder($0, $1, sortBy: sortKey, order: sortOrder, detailResolver: detailResolver) }
        return folders + files
    }

    /// Evaluates deterministic ordering between two items for `sortKey` and `sortOrder`.
    public static func areInIncreasingOrder(
        _ lhs: MediaSourceItem,
        _ rhs: MediaSourceItem,
        sortBy sortKey: MediaSortKey,
        order sortOrder: MediaSortOrder,
        detailResolver: ((String) -> (resolution: Int?, duration: Double?))? = nil
    ) -> Bool {
        let nameCompare = lhs.name.localizedStandardCompare(rhs.name)
        switch sortKey {
        case .name:
            return compareName(lhs, rhs, nameCompare: nameCompare, order: sortOrder)
        case .date:
            let lDate = lhs.modifiedDate ?? .distantPast
            let rDate = rhs.modifiedDate ?? .distantPast
            return compareValues(lDate, rDate, lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: sortOrder, tieOrder: .ascending)
        case .size:
            return compareValues(lhs.size, rhs.size, lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: sortOrder, tieOrder: .ascending)
        case .type:
            return compareType(lhs, rhs, nameCompare: nameCompare, order: sortOrder)
        case .kind:
            return compareValues(kindRank(for: lhs), kindRank(for: rhs), lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: sortOrder, tieOrder: sortOrder)
        case .resolution:
            let lRes = Double(detailResolver?(lhs.id).resolution ?? 0)
            let rRes = Double(detailResolver?(rhs.id).resolution ?? 0)
            return comparePositiveMetric(lRes, rRes, lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: sortOrder)
        case .duration:
            let lDur = detailResolver?(lhs.id).duration ?? 0
            let rDur = detailResolver?(rhs.id).duration ?? 0
            return comparePositiveMetric(lDur, rDur, lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: sortOrder)
        }
    }

    private static func compareName(
        _ lhs: MediaSourceItem,
        _ rhs: MediaSourceItem,
        nameCompare: ComparisonResult,
        order: MediaSortOrder
    ) -> Bool {
        if nameCompare == .orderedSame {
            return order == .ascending ? lhs.id < rhs.id : lhs.id > rhs.id
        }
        return order == .ascending ? nameCompare == .orderedAscending : nameCompare == .orderedDescending
    }

    private static func compareValues<T: Comparable>(
        _ lVal: T,
        _ rVal: T,
        lhs: MediaSourceItem,
        rhs: MediaSourceItem,
        nameCompare: ComparisonResult,
        order: MediaSortOrder,
        tieOrder: MediaSortOrder
    ) -> Bool {
        if lVal == rVal {
            return compareName(lhs, rhs, nameCompare: nameCompare, order: tieOrder)
        }
        return order == .ascending ? lVal < rVal : lVal > rVal
    }

    private static func compareType(
        _ lhs: MediaSourceItem,
        _ rhs: MediaSourceItem,
        nameCompare: ComparisonResult,
        order: MediaSortOrder
    ) -> Bool {
        let lExt = (lhs.name as NSString).pathExtension
        let rExt = (rhs.name as NSString).pathExtension
        let extCompare = lExt.localizedStandardCompare(rExt)
        if extCompare == .orderedSame {
            return compareName(lhs, rhs, nameCompare: nameCompare, order: order)
        }
        return order == .ascending ? extCompare == .orderedAscending : extCompare == .orderedDescending
    }

    private static func comparePositiveMetric(
        _ lVal: Double,
        _ rVal: Double,
        lhs: MediaSourceItem,
        rhs: MediaSourceItem,
        nameCompare: ComparisonResult,
        order: MediaSortOrder
    ) -> Bool {
        if lVal <= 0 && rVal <= 0 {
            return compareName(lhs, rhs, nameCompare: nameCompare, order: .ascending)
        }
        if lVal <= 0 { return false }
        if rVal <= 0 { return true }
        return compareValues(lVal, rVal, lhs: lhs, rhs: rhs, nameCompare: nameCompare, order: order, tieOrder: .ascending)
    }

    /// Numerical kind rank for grouping media by category:
    /// - 0: Images
    /// - 1: Videos
    /// - 2: Documents and PDFs
    /// - 3: Other
    private static func kindRank(for item: MediaSourceItem) -> Int {
        if item.type == .folder {
            return -1
        }
        let ext = (item.name as NSString).pathExtension.lowercased()
        if SupportedMediaTypes.isImage(extension: ext) {
            return 0
        }
        if SupportedMediaTypes.isVideo(extension: ext) {
            return 1
        }
        if SupportedMediaTypes.isDocument(extension: ext) || ext == "pdf" {
            return 2
        }
        return 3
    }
}
