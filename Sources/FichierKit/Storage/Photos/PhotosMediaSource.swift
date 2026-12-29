//
//  PhotosMediaSource.swift
//  FichierKit
//

import Foundation
import Photos

/// Media source backed by the system PhotoKit library.
///
/// Returns albums as folders at the root level, and photos/videos within selected albums.
/// Advertises `.grid` layout and supports date and name sorting.
public final class PhotosMediaSource: MediaSource, Sendable {
    public let id: String = "photos"
    public let displayName: String = "Photos"
    public let preferredLayout: MediaSourceLayout = .grid
    public let supportedSortKeys: Set<MediaSortKey> = [.date, .name, .kind, .resolution, .duration]

    public init() {}

    /// Current PhotoKit authorization status.
    public var authorizationStatus: PhotosAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .authorized
        case .limited: return .limited
        @unknown default: return .denied
        }
    }

    /// Prompts the user for PhotoKit access permissions.
    public func requestAuthorization() async -> PhotosAuthorizationStatus {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .authorized
        case .limited: return .limited
        @unknown default: return .denied
        }
    }

    /// Fetches albums (when `folder == nil`) or assets within a chosen album.
    public func fetchItems(
        in folder: MediaSourceItem?,
        sortBy sortKey: MediaSortKey,
        order sortOrder: MediaSortOrder,
        page: Int,
        pageSize: Int
    ) async throws -> [MediaSourceItem] {
        guard authorizationStatus == .authorized || authorizationStatus == .limited else {
            throw NSError(
                domain: "PhotosMediaSource",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Photos access is not authorized."]
            )
        }

        if let folder {
            return loadAssets(in: folder.path, sortBy: sortKey, order: sortOrder, page: page, pageSize: pageSize)
        } else {
            return loadAlbums(sortBy: sortKey, order: sortOrder, page: page, pageSize: pageSize)
        }
    }

    // MARK: - Private Enumeration Helpers

    private func loadAlbums(
        sortBy sortKey: MediaSortKey,
        order sortOrder: MediaSortOrder,
        page: Int,
        pageSize: Int
    ) -> [MediaSourceItem] {
        var albums: [MediaSourceItem] = []

        let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
            (.smartAlbumUserLibrary, "Recents"),
            (.smartAlbumFavorites, "Favorites"),
            (.smartAlbumVideos, "Videos"),
            (.smartAlbumScreenshots, "Screenshots")
        ]

        for (subtype, fallbackTitle) in smartSubtypes {
            let result = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            result.enumerateObjects { collection, _, _ in
                let count = collection.estimatedAssetCount != NSNotFound
                    ? collection.estimatedAssetCount
                    : PHAsset.fetchAssets(in: collection, options: nil).count

                if count > 0 || subtype == .smartAlbumUserLibrary {
                    let item = MediaSourceItem(
                        id: "album_\(collection.localIdentifier)",
                        name: collection.localizedTitle ?? fallbackTitle,
                        path: collection.localIdentifier,
                        type: .folder,
                        size: Int64(count),
                        modifiedDate: collection.startDate ?? collection.endDate
                    )
                    albums.append(item)
                }
            }
        }

        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userAlbums.enumerateObjects { collection, _, _ in
            let count = collection.estimatedAssetCount != NSNotFound
                ? collection.estimatedAssetCount
                : PHAsset.fetchAssets(in: collection, options: nil).count

            let item = MediaSourceItem(
                id: "album_\(collection.localIdentifier)",
                name: collection.localizedTitle ?? "Album",
                path: collection.localIdentifier,
                type: .folder,
                size: Int64(count),
                modifiedDate: collection.startDate ?? collection.endDate
            )
            albums.append(item)
        }

        let sorted = albums.sorted { lhs, rhs in
            switch sortKey {
            case .name:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame {
                    return sortOrder == .ascending ? lhs.id < rhs.id : lhs.id > rhs.id
                }
                return sortOrder == .ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            case .date:
                let lDate = lhs.modifiedDate ?? .distantPast
                let rDate = rhs.modifiedDate ?? .distantPast
                if lDate == rDate {
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return sortOrder == .ascending ? lDate < rDate : lDate > rDate
            default:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                return sortOrder == .ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            }
        }

        let startIndex = page * pageSize
        guard startIndex < sorted.count else { return [] }
        let endIndex = min(startIndex + pageSize, sorted.count)
        return Array(sorted[startIndex..<endIndex])
    }

    private func loadAssets(
        in collectionIdentifier: String,
        sortBy sortKey: MediaSortKey,
        order sortOrder: MediaSortOrder,
        page: Int,
        pageSize: Int
    ) -> [MediaSourceItem] {
        let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [collectionIdentifier], options: nil)
        guard let collection = collections.firstObject else { return [] }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType == %d || mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        let isAscending = sortOrder == .ascending

        if sortKey == .date {
            return fetchDateSortedAssets(
                in: collection,
                options: options,
                page: page,
                pageSize: pageSize,
                isAscending: isAscending
            )
        }

        // PhotoKit in-memory sort for name, kind, resolution, duration
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetchResult = PHAsset.fetchAssets(in: collection, options: options)
        let totalCount = fetchResult.count
        guard totalCount > 0 else { return [] }

        var namedAssets: [(asset: PHAsset, fileName: String)] = []
        namedAssets.reserveCapacity(totalCount)
        fetchResult.enumerateObjects { asset, _, _ in
            namedAssets.append((asset, Self.resolveAssetFileName(asset)))
        }

        sortNamedAssets(&namedAssets, sortBy: sortKey, isAscending: isAscending)

        let startIndex = page * pageSize
        guard startIndex < namedAssets.count else { return [] }
        let endIndex = min(startIndex + pageSize, namedAssets.count)

        return namedAssets[startIndex..<endIndex].map { entry in
            makeMediaSourceItem(for: entry.asset, fileName: entry.fileName)
        }
    }

    private func fetchDateSortedAssets(
        in collection: PHAssetCollection,
        options: PHFetchOptions,
        page: Int,
        pageSize: Int,
        isAscending: Bool
    ) -> [MediaSourceItem] {
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: isAscending)]
        let fetchResult = PHAsset.fetchAssets(in: collection, options: options)
        let totalCount = fetchResult.count
        let startIndex = page * pageSize
        guard startIndex < totalCount else { return [] }
        let endIndex = min(startIndex + pageSize, totalCount)

        return (startIndex..<endIndex).map { index in
            let asset = fetchResult.object(at: index)
            return makeMediaSourceItem(for: asset, fileName: Self.resolveAssetFileName(asset))
        }
    }

    private func sortNamedAssets(
        _ namedAssets: inout [(asset: PHAsset, fileName: String)],
        sortBy sortKey: MediaSortKey,
        isAscending: Bool
    ) {
        namedAssets.sort { lhs, rhs in
            Self.areNamedAssetsOrdered(lhs, rhs, sortBy: sortKey, isAscending: isAscending)
        }
    }

    private static func areNamedAssetsOrdered(
        _ lhs: (asset: PHAsset, fileName: String),
        _ rhs: (asset: PHAsset, fileName: String),
        sortBy sortKey: MediaSortKey,
        isAscending: Bool
    ) -> Bool {
        switch sortKey {
        case .name:
            let cmp = lhs.fileName.localizedStandardCompare(rhs.fileName)
            if cmp == .orderedSame {
                return isAscending
                    ? lhs.asset.localIdentifier < rhs.asset.localIdentifier
                    : lhs.asset.localIdentifier > rhs.asset.localIdentifier
            }
            return isAscending ? cmp == .orderedAscending : cmp == .orderedDescending
        case .kind:
            let lKind = lhs.asset.mediaType == .image ? 0 : 1
            let rKind = rhs.asset.mediaType == .image ? 0 : 1
            if lKind != rKind {
                return isAscending ? lKind < rKind : lKind > rKind
            }
            return breakTieByNameThenID(lhs, rhs)
        case .resolution:
            let (lMult, lOverflow) = lhs.asset.pixelWidth.multipliedReportingOverflow(by: lhs.asset.pixelHeight)
            let (rMult, rOverflow) = rhs.asset.pixelWidth.multipliedReportingOverflow(by: rhs.asset.pixelHeight)
            let lRes = lOverflow ? 0 : lMult
            let rRes = rOverflow ? 0 : rMult
            return comparePositiveMetric(lRes, rRes, isAscending: isAscending) ?? breakTieByNameThenID(lhs, rhs)
        case .duration:
            return comparePositiveMetric(lhs.asset.duration, rhs.asset.duration, isAscending: isAscending)
                ?? breakTieByNameThenID(lhs, rhs)
        default:
            let cmp = lhs.fileName.localizedStandardCompare(rhs.fileName)
            return isAscending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    private static func breakTieByNameThenID(
        _ lhs: (asset: PHAsset, fileName: String),
        _ rhs: (asset: PHAsset, fileName: String)
    ) -> Bool {
        let cmp = lhs.fileName.localizedStandardCompare(rhs.fileName)
        if cmp == .orderedSame {
            return lhs.asset.localIdentifier < rhs.asset.localIdentifier
        }
        return cmp == .orderedAscending
    }

    private static func comparePositiveMetric<T: Comparable & Numeric>(
        _ lhsValue: T,
        _ rhsValue: T,
        isAscending: Bool
    ) -> Bool? {
        if lhsValue <= 0 && rhsValue <= 0 { return nil }
        if lhsValue <= 0 { return false }
        if rhsValue <= 0 { return true }
        if lhsValue == rhsValue { return nil }
        return isAscending ? lhsValue < rhsValue : lhsValue > rhsValue
    }

    private func makeMediaSourceItem(for asset: PHAsset, fileName: String) -> MediaSourceItem {
        let isVideo = asset.mediaType == .video
        let estimatedSize = Int64(asset.pixelWidth * asset.pixelHeight * (isVideo ? 1 : 4))
        let subtype: PhotoSubtype? = isVideo ? nil : Self.resolvePhotoSubtype(for: asset, fileName: fileName)
        return MediaSourceItem(
            id: "ph_\(asset.localIdentifier)",
            name: fileName,
            path: asset.localIdentifier,
            type: isVideo ? .video : .image,
            size: estimatedSize,
            modifiedDate: asset.creationDate,
            phAssetIdentifier: asset.localIdentifier,
            photoSubtype: subtype
        )
    }

    private static func resolvePhotoSubtype(for asset: PHAsset, fileName: String) -> PhotoSubtype {
        let subtypes = asset.mediaSubtypes
        if subtypes.contains(.photoLive) {
            return .livePhoto
        }
        if subtypes.contains(.photoPanorama) {
            return .panorama
        }
        if subtypes.contains(.photoDepthEffect) {
            return .portrait
        }
        if subtypes.contains(.photoScreenshot) {
            return .screenshot
        }
        if subtypes.contains(.photoHDR) {
            return .hdr
        }
        let ext = (fileName as NSString).pathExtension
        return PhotoSubtype.from(extension: ext)
    }

    private static func resolveAssetFileName(_ asset: PHAsset) -> String {
        let isVideo = asset.mediaType == .video
        let ext = isVideo ? "mov" : "jpg"
        let defaultName = "IMG_\(asset.localIdentifier.prefix(8)).\(ext)"
        return (asset.value(forKey: "filename") as? String) ?? defaultName
    }
}
