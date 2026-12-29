//
//  SMBImageLoader.swift
//  FichierKit
//
//

import Foundation
import ImageIO
import Wappn
#if canImport(UIKit)
import UIKit
#endif

/// Actor-isolated SMB thumbnail and full-image loader using memory-only bounded `NSCache`
/// to comply with tvOS storage constraints while maintaining smooth scrolling and 4K quality.
public actor SMBImageLoader {
    public static let shared = SMBImageLoader()

    #if canImport(UIKit)
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 48 * 1024 * 1024 // 48 MB bounded thumbnail cache
        return cache
    }()

    private let fullImageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 96 * 1024 * 1024 // 96 MB bounded 4K image cache
        return cache
    }()
    #endif

    /// Maximum byte size downloaded for standard raster full-resolution image decoding (50 MB).
    public static let maxFullImageDownloadBytes: Int64 = 50 * 1024 * 1024

    /// Maximum byte size downloaded for camera RAW full-resolution image decoding (150 MB).
    public static let maxRawImageDownloadBytes: Int64 = 150 * 1024 * 1024

    /// Returns the appropriate full-image download byte cap for the given file name.
    public static func maxDownloadBytes(forFileName fileName: String) -> Int64 {
        let ext = (fileName as NSString).pathExtension
        return PhotoSubtype.from(extension: ext) == .raw
            ? maxRawImageDownloadBytes
            : maxFullImageDownloadBytes
    }

    private let maxThumbnailDownloadBytes: Int64 = 25 * 1024 * 1024
    private let downloadLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 2)

    public init() {}

    #if canImport(UIKit)
    /// Loads and downsamples an SMB image file for thumbnail presentation without writing to disk.
    public func loadThumbnail(
        sourceID: String,
        share: String,
        path: String,
        fileName: String? = nil,
        fileSize: Int64 = 0,
        modifiedDate: Date? = nil,
        targetSize: CGSize,
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared
    ) async -> UIImage? {
        let ext = (path as NSString).pathExtension.lowercased()
        guard SupportedMediaTypes.isImage(extension: ext) else {
            return nil
        }

        let maxPixelSize = Self.canonicalThumbnailDimension(for: targetSize)
        let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let cacheKey = "\(sourceID)|\(share)/\(normalizedPath)|thumb|\(Int(maxPixelSize))"
        if let cached = cachedThumbnail(forKey: cacheKey) {
            return cached
        }

        let resolvedName = fileName ?? (normalizedPath as NSString).lastPathComponent
        let diskKey = MediaCacheManager.shared.thumbnailKey(
            for: share,
            path: normalizedPath,
            name: resolvedName,
            size: fileSize,
            modifiedDate: modifiedDate,
            isVideo: false,
            dimension: maxPixelSize,
            connectionID: sourceID
        )
        if let diskCached = await MediaCacheManager.shared.getThumbnailAsync(for: diskKey) {
            storeThumbnail(diskCached, forKey: cacheKey)
            return diskCached
        }

        guard !Task.isCancelled else { return nil }
        guard let sharesSource = await resolver.resolve(sourceID: sourceID) as? SharesMediaSource else {
            return nil
        }

        do {
            return try await downloadLimiter.withPermit {
                await self.fetchAndStoreThumbnail(
                    sharesSource: sharesSource,
                    location: (share: share, path: path),
                    maxPixelSize: maxPixelSize,
                    cacheKey: cacheKey,
                    diskKey: diskKey
                )
            }
        } catch {
            loge("Thumbnail permit acquisition failed for \(FichierKitLog.redacted(path)): \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchAndStoreThumbnail(
        sharesSource: SharesMediaSource,
        location: (share: String, path: String),
        maxPixelSize: CGFloat,
        cacheKey: String,
        diskKey: String
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cachedThumbnail(forKey: cacheKey) {
            return cached
        }

        let data: Data
        do {
            data = try await sharesSource.client.readFileData(
                share: location.share,
                path: location.path,
                maxBytes: maxThumbnailDownloadBytes
            )
        } catch {
            loge("Failed to read thumbnail data for \(FichierKitLog.redacted(location.share))/\(FichierKitLog.redacted(location.path)): \(error.localizedDescription)")
            return nil
        }

        guard !Task.isCancelled, !data.isEmpty else { return nil }
        let decoded = await Self.decodeDownsampledImageAsync(from: data, maxPixelSize: maxPixelSize)
        guard !Task.isCancelled, let decoded else {
            if !Task.isCancelled {
                logw("Failed to decode downsampled image from \(data.count) bytes for \(FichierKitLog.redacted(location.path))")
            }
            return nil
        }

        storeThumbnail(decoded, forKey: cacheKey)
        Task(priority: .utility) {
            await MediaCacheManager.shared.saveThumbnailAsync(decoded, for: diskKey)
        }
        return decoded
    }

    private func cachedThumbnail(forKey key: String) -> UIImage? {
        thumbnailCache.object(forKey: key as NSString)
    }

    /// Checks if a thumbnail is already cached in memory or on disk for an SMB image item.
    public func hasCachedThumbnail(
        sourceID: String,
        share: String,
        path: String,
        fileName: String? = nil,
        fileSize: Int64 = 0,
        modifiedDate: Date? = nil,
        targetSize: CGSize
    ) -> Bool {
        let maxPixelSize = Self.canonicalThumbnailDimension(for: targetSize)
        let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let cacheKey = "\(sourceID)|\(share)/\(normalizedPath)|thumb|\(Int(maxPixelSize))"
        if cachedThumbnail(forKey: cacheKey) != nil {
            return true
        }
        let resolvedName = fileName ?? (normalizedPath as NSString).lastPathComponent
        let thumbnailURL = MediaCacheManager.shared.thumbnailFileURL(
            for: share,
            path: normalizedPath,
            name: resolvedName,
            size: fileSize,
            modifiedDate: modifiedDate,
            isVideo: false,
            dimension: maxPixelSize,
            connectionID: sourceID
        )
        return FileManager.default.fileExists(atPath: thumbnailURL.path)
    }

    /// Checks if a thumbnail is already cached in memory or on disk for a local file URL.
    public func hasCachedLocalThumbnail(url: URL, targetSize: CGSize) -> Bool {
        let maxPixelSize = Self.canonicalThumbnailDimension(for: targetSize)
        let standardizedPath = url.standardizedFileURL.path
        let cacheKey = "local|\(standardizedPath)|thumb|\(Int(maxPixelSize))"
        if cachedThumbnail(forKey: cacheKey) != nil {
            return true
        }
        let thumbnailURL = MediaCacheManager.shared.thumbnailFileURL(for: "", path: standardizedPath, dimension: maxPixelSize)
        return FileManager.default.fileExists(atPath: thumbnailURL.path)
    }

    private func storeThumbnail(_ image: UIImage, forKey key: String) {
        thumbnailCache.setObject(image, forKey: key as NSString, cost: image.estimatedDecodedByteCost)
    }

    private nonisolated static func canonicalThumbnailDimension(for targetSize: CGSize) -> CGFloat {
        let requested = max(targetSize.width, targetSize.height) * 2
        return requested > SMBVideoThumbnailLoader.standardMaxDimension
            ? min(800, requested)
            : SMBVideoThumbnailLoader.standardMaxDimension
    }

    /// Loads and downsamples a local image file for thumbnail presentation without hitting the network.
    public func loadLocalThumbnail(url: URL, targetSize: CGSize) async -> UIImage? {
        guard url.isFileURL, !Task.isCancelled else { return nil }
        let ext = url.pathExtension.lowercased()
        guard SupportedMediaTypes.isImage(extension: ext) else {
            return nil
        }

        let maxPixelSize = Self.canonicalThumbnailDimension(for: targetSize)
        let cacheKey = "local|\(url.standardizedFileURL.path)|thumb|\(Int(maxPixelSize))" as NSString
        if let cached = thumbnailCache.object(forKey: cacheKey) {
            return cached
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            loge("Failed to read local image data from \(FichierKitLog.redacted(url.path)): \(error.localizedDescription)")
            return nil
        }

        guard !Task.isCancelled, !data.isEmpty else { return nil }
        let decoded = await Self.decodeDownsampledImageAsync(from: data, maxPixelSize: maxPixelSize)
        guard !Task.isCancelled, let decoded else {
            if !Task.isCancelled {
                logw("Failed to decode local image at \(FichierKitLog.redacted(url.path))")
            }
            return nil
        }

        thumbnailCache.setObject(decoded, forKey: cacheKey, cost: decoded.estimatedDecodedByteCost)
        return decoded
    }

    /// Loads a full-resolution (up to 4K display bounds) SMB image for full-screen viewing.
    public func loadFullImage(
        sourceID: String,
        share: String,
        path: String,
        maxDimension: CGFloat = 3840,
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared
    ) async -> UIImage? {
        let ext = (path as NSString).pathExtension.lowercased()
        guard SupportedMediaTypes.isImage(extension: ext) else {
            return nil
        }

        let cacheKey = "\(sourceID)|\(share)/\(path)|full|\(Int(maxDimension))" as NSString
        if let cached = fullImageCache.object(forKey: cacheKey) {
            return cached
        }

        guard !Task.isCancelled else { return nil }
        guard let sharesSource = await resolver.resolve(sourceID: sourceID) as? SharesMediaSource else {
            return nil
        }

        let data: Data
        do {
            data = try await sharesSource.client.readFileData(
                share: share,
                path: path,
                maxBytes: Self.maxDownloadBytes(forFileName: path)
            )
        } catch {
            loge("Failed to read full image data for \(FichierKitLog.redacted(share))/\(FichierKitLog.redacted(path)): \(error.localizedDescription)")
            return nil
        }

        guard !Task.isCancelled, !data.isEmpty else { return nil }
        let decoded = await Self.decodeDownsampledImageAsync(from: data, maxPixelSize: maxDimension)
        guard !Task.isCancelled, let decoded else {
            if !Task.isCancelled {
                logw("Failed to decode full image from \(data.count) bytes for \(FichierKitLog.redacted(path))")
            }
            return nil
        }

        fullImageCache.setObject(decoded, forKey: cacheKey, cost: decoded.estimatedDecodedByteCost)
        return decoded
    }

    /// Clears all cached in-memory SMB images to free RAM cleanly.
    public func clearCache() {
        thumbnailCache.removeAllObjects()
        fullImageCache.removeAllObjects()
    }

    /// Decodes a downsampled image on the cooperative concurrent executor (off the `SMBImageLoader` actor)
    /// while preserving structured cancellation and priority escalation.
    private nonisolated static func decodeDownsampledImageAsync(from data: Data, maxPixelSize: CGFloat) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return decodeDownsampledImage(from: data, maxPixelSize: maxPixelSize)
    }

    public nonisolated static func decodeDownsampledImage(from data: Data, maxPixelSize: CGFloat) -> UIImage? {
        guard !data.isEmpty, maxPixelSize > 0 else {
            return nil
        }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }

        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize.rounded(.down))
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, downsampleOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    public nonisolated static func decodeDownsampledImage(from url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard maxPixelSize > 0 else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize.rounded(.down))
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
    #else
    public func loadThumbnail(
        sourceID: String,
        share: String,
        path: String,
        targetSize: CGSize,
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared
    ) async -> Any? {
        nil
    }

    public func loadLocalThumbnail(url: URL, targetSize: CGSize) async -> Any? {
        nil
    }

    public func loadFullImage(
        sourceID: String,
        share: String,
        path: String,
        maxDimension: CGFloat = 3840,
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared
    ) async -> Any? {
        nil
    }

    public func clearCache() {}
    #endif
}
