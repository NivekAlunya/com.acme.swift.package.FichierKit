//
//  SMBVideoThumbnailLoader.swift
//  FichierKit
//
//

import Foundation
import AVFoundation
import Synchronization
import Wappn
#if canImport(UIKit)
import UIKit
#endif

/// Actor-isolated video thumbnail generator and bounded in-memory `NSCache` for `FichierKit` media items.
///
/// Generates frame thumbnails for both native (`AVAssetImageGenerator` via direct `smbstream://`
/// `AVAssetResourceLoaderDelegate` or local file URLs) and extended (`VLCKit` via direct `smb://` URLs
/// and credentials) containers, while strictly respecting tvOS memory constraints and cooperative task cancellation.
public actor SMBVideoThumbnailLoader {
    public static let shared = SMBVideoThumbnailLoader()

    /// Canonical bounding pixel dimension shared across list rows and grid cards to avoid duplicate fetches.
    public static let standardMaxDimension: CGFloat = MediaCacheManager.standardThumbnailDimension

    #if canImport(UIKit)
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    #endif

    private let localLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 2)
    private let smbLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 1)
    private var isPlaybackActive: Bool = false
    private var activeSMBExtractionCancel: (@Sendable () -> Void)?

    public init() {}

    /// Pauses or resumes new remote SMB thumbnail extractions while video playback is active,
    /// immediately cancelling any in-flight SMB thumbnail extraction.
    public func setPlaybackActive(_ active: Bool) {
        isPlaybackActive = active
        if active {
            activeSMBExtractionCancel?()
            activeSMBExtractionCancel = nil
        }
    }

    private func setActiveSMBExtractionCancel(_ cancel: (@Sendable () -> Void)?) {
        if isPlaybackActive {
            cancel?()
            activeSMBExtractionCancel = nil
            return
        }
        activeSMBExtractionCancel = cancel
    }

    #if canImport(UIKit)
    /// Generates or returns a cached thumbnail for a remote SMB video item.
    public func loadThumbnail(
        sourceID: String,
        share: String,
        path: String,
        fileName: String,
        fileSize: Int64,
        modifiedDate: Date? = nil,
        targetSize: CGSize = CGSize(width: 380, height: 260),
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared,
        itemID: String? = nil
    ) async -> UIImage? {
        let ext = Self.fileExtension(fileName: fileName, fallbackPath: path)
        guard SupportedMediaTypes.isVideo(extension: ext) else {
            return nil
        }

        let maxDimension = Self.canonicalDimension(for: targetSize)
        let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let cacheKey = "\(sourceID)|\(share)/\(normalizedPath)|vidthumb|\(Int(maxDimension))"
        if let cached = cachedThumbnail(forKey: cacheKey) {
            return cached
        }

        let diskKey = MediaCacheManager.shared.thumbnailKey(
            for: share,
            path: normalizedPath,
            name: fileName,
            size: fileSize,
            modifiedDate: modifiedDate,
            isVideo: true,
            dimension: maxDimension,
            connectionID: sourceID
        )
        if let diskCached = await MediaCacheManager.shared.getThumbnailAsync(for: diskKey) {
            storeThumbnail(diskCached, forKey: cacheKey)
            return diskCached
        }

        // Brief debounce to avoid saturating SMB sockets when rapidly scrolling down a folder.
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return nil }

        if let cached = cachedThumbnail(forKey: cacheKey) {
            return cached
        }

        guard let sharesSource = await resolver.resolve(sourceID: sourceID) as? SharesMediaSource else {
            return nil
        }

        let sourceItem = itemID.map { resolvedID in
            MediaSourceItem(
                id: resolvedID,
                name: fileName,
                path: normalizedPath,
                type: .video,
                size: fileSize,
                modifiedDate: modifiedDate,
                sourceID: sourceID,
                smbShare: share,
                smbPath: normalizedPath
            )
        }
        let request = SMBVideoThumbnailRequest(
            share: share,
            path: path,
            fileName: fileName,
            fileSize: fileSize,
            maxDimension: maxDimension,
            cacheKey: cacheKey,
            itemID: itemID,
            sourceItem: sourceItem
        )
        let image = await fetchSMBThumbnail(sharesSource: sharesSource, request: request)

        if let image, !Task.isCancelled {
            storeThumbnail(image, forKey: cacheKey)
            Task(priority: .utility) {
                await MediaCacheManager.shared.saveThumbnailAsync(image, for: diskKey)
            }
        }

        return image
    }

    /// Generates or returns a cached thumbnail for a local video file URL.
    public func loadThumbnail(
        from localURL: URL,
        fileName: String? = nil,
        targetSize: CGSize = CGSize(width: 380, height: 260),
        itemID: String? = nil
    ) async -> UIImage? {
        guard localURL.isFileURL, !Task.isCancelled else { return nil }

        let resolvedName = fileName ?? localURL.lastPathComponent
        let ext = Self.fileExtension(fileName: resolvedName, fallbackPath: localURL.path)
        guard SupportedMediaTypes.isVideo(extension: ext) else {
            return nil
        }

        let maxDimension = Self.canonicalDimension(for: targetSize)
        let standardizedPath = localURL.standardizedFileURL.path
        let cacheKey = "local|\(standardizedPath)|vidthumb|\(Int(maxDimension))"
        if let cached = cachedThumbnail(forKey: cacheKey) {
            return cached
        }

        let diskKey = MediaCacheManager.shared.thumbnailKey(
            for: "",
            path: standardizedPath,
            dimension: maxDimension
        )
        if let diskCached = await MediaCacheManager.shared.getThumbnailAsync(for: diskKey) {
            storeThumbnail(diskCached, forKey: cacheKey)
            return diskCached
        }

        let image = try? await localLimiter.withPermit {
            guard !Task.isCancelled else { return nil as UIImage? }
            if let cached = await self.cachedThumbnail(forKey: cacheKey) {
                return cached
            }
            return await Self.extractLocalThumbnail(
                from: localURL,
                fileExtension: ext,
                maxDimension: maxDimension,
                itemID: itemID
            )
        }

        if let image, !Task.isCancelled {
            storeThumbnail(image, forKey: cacheKey)
            Task(priority: .utility) {
                await MediaCacheManager.shared.saveThumbnailAsync(image, for: diskKey)
            }
        }

        return image
    }

    /// Clears all cached in-memory video thumbnails.
    public func clearCache() {
        thumbnailCache.removeAllObjects()
    }

    private func cachedThumbnail(forKey key: String) -> UIImage? {
        thumbnailCache.object(forKey: key as NSString)
    }

    /// Checks if a thumbnail is already cached in memory or on disk for an SMB video item.
    public func hasCachedThumbnail(
        sourceID: String,
        share: String,
        path: String,
        fileName: String? = nil,
        fileSize: Int64 = 0,
        modifiedDate: Date? = nil,
        targetSize: CGSize
    ) -> Bool {
        let maxDimension = Self.canonicalDimension(for: targetSize)
        let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let cacheKey = "\(sourceID)|\(share)/\(normalizedPath)|vidthumb|\(Int(maxDimension))"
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
            isVideo: true,
            dimension: maxDimension,
            connectionID: sourceID
        )
        return FileManager.default.fileExists(atPath: thumbnailURL.path)
    }

    /// Checks if a thumbnail is already cached in memory or on disk for a local video file URL.
    public func hasCachedLocalThumbnail(url: URL, targetSize: CGSize) -> Bool {
        let maxDimension = Self.canonicalDimension(for: targetSize)
        let standardizedPath = url.standardizedFileURL.path
        let cacheKey = "local|\(standardizedPath)|vidthumb|\(Int(maxDimension))"
        if cachedThumbnail(forKey: cacheKey) != nil {
            return true
        }
        let thumbnailURL = MediaCacheManager.shared.thumbnailFileURL(for: "", path: standardizedPath, dimension: maxDimension)
        return FileManager.default.fileExists(atPath: thumbnailURL.path)
    }

    private func storeThumbnail(_ image: UIImage, forKey key: String) {
        thumbnailCache.setObject(image, forKey: key as NSString, cost: image.estimatedDecodedByteCost)
    }

    // MARK: - Private SMB Stream Fetching

    private func fetchSMBThumbnail(
        sharesSource: SharesMediaSource,
        request: SMBVideoThumbnailRequest
    ) async -> UIImage? {
        try? await smbLimiter.withPermit {
            guard !Task.isCancelled else { return nil as UIImage? }
            if await self.isPlaybackActive {
                return nil
            }
            if let cached = await self.cachedThumbnail(forKey: request.cacheKey) {
                return cached
            }

            let resolvedSize: Int64
            if request.fileSize > 0 {
                resolvedSize = request.fileSize
            } else {
                do {
                    resolvedSize = try await sharesSource.client.fileSize(share: request.share, path: request.path)
                } catch {
                    logw("Failed to resolve SMB video size for \(FichierKitLog.redacted(request.path)): \(error.localizedDescription)")
                    resolvedSize = 0
                }
            }

            guard resolvedSize > 0, !Task.isCancelled else {
                return nil
            }

            return await Self.extractSMBFrame(
                client: sharesSource.client,
                server: sharesSource.server,
                password: sharesSource.password,
                share: request.share,
                path: request.path,
                fileName: request.fileName,
                fileSize: resolvedSize,
                maxDimension: request.maxDimension,
                itemID: request.itemID,
                sourceItem: request.sourceItem,
                onRegisterCancel: { [weak self] cancel in
                    await self?.setActiveSMBExtractionCancel(cancel)
                }
            )
        }
    }

    /// Extracts a representative frame from a remote SMB video, bypassing cache and concurrency limiting.
    ///
    /// Native containers try `AVFoundation` first and fall back to `VLCKit`; extended containers
    /// (MKV, AVI, WebM, ...) use the reverse order. Callers own caching and concurrency policy.
    public nonisolated static func extractSMBFrame(
        client: any SMBClientProtocol,
        server: SavedSMBConnection? = nil,
        password: String = "",
        share: String,
        path: String,
        fileName: String,
        fileSize: Int64,
        maxDimension: CGFloat = standardMaxDimension,
        itemID: String? = nil,
        sourceItem: MediaSourceItem? = nil,
        sampleAttempt: Int = 0,
        preferVLC: Bool = false,
        onRegisterCancel: (@Sendable ((@Sendable () -> Void)?) async -> Void)? = nil
    ) async -> UIImage? {
        guard fileSize > 0, !Task.isCancelled else { return nil }
        let ext = fileExtension(fileName: fileName, fallbackPath: path)
        if !preferVLC && !SupportedMediaTypes.isExtendedVideo(extension: ext) {
            let request = SMBVideoThumbnailRequest(
                share: share,
                path: path,
                fileName: fileName,
                fileSize: fileSize,
                maxDimension: maxDimension,
                cacheKey: "",
                itemID: itemID,
                sourceItem: sourceItem
            )
            if let nativeImage = await extractWithSMBAVFoundation(
                client: client,
                request: request,
                timeoutSeconds: 8.0,
                sampleAttempt: sampleAttempt,
                onRegisterCancel: onRegisterCancel
            ) {
                return nativeImage
            }
            guard !Task.isCancelled else { return nil }
            return await extractWithDirectSMBVLC(
                server: server, password: password, share: share, path: path,
                maxDimension: maxDimension, sampleAttempt: sampleAttempt,
                itemID: itemID, sourceItem: sourceItem
            )
        }
        return await extractWithDirectSMBVLC(
            server: server, password: password, share: share, path: path,
            maxDimension: maxDimension, sampleAttempt: sampleAttempt,
            itemID: itemID, sourceItem: sourceItem
        )
    }

    #else
    public func loadThumbnail(
        sourceID: String,
        share: String,
        path: String,
        fileName: String,
        fileSize: Int64,
        targetSize: CGSize = CGSize(width: 380, height: 260),
        resolver: any MediaSourceResolverProtocol = DefaultMediaSourceResolver.shared
    ) async -> Any? {
        nil
    }

    public func loadThumbnail(
        from localURL: URL,
        fileName: String? = nil,
        targetSize: CGSize = CGSize(width: 380, height: 260)
    ) async -> Any? {
        nil
    }

    public func clearCache() {}
    #endif

    nonisolated static func cancelAVWithTimeout<T: Sendable>(
        timeoutSeconds: Double,
        onAbort: (@Sendable () -> Void)? = nil,
        operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        guard !Task.isCancelled else { return nil }

        let state = Mutex<(
            continuation: CheckedContinuation<T?, Never>?,
            operationTask: Task<Void, Never>?,
            timeoutTask: Task<Void, Never>?,
            isFinished: Bool
        )>((nil, nil, nil, false))

        let finish: @Sendable (T?, Bool) -> Void = { value, shouldAbort in
            let toResume = state.withLock { current -> CheckedContinuation<T?, Never>? in
                guard !current.isFinished else { return nil }
                current.isFinished = true
                current.operationTask?.cancel()
                current.timeoutTask?.cancel()
                let cont = current.continuation
                current.continuation = nil
                return cont
            }
            if shouldAbort {
                onAbort?()
            }
            toResume?.resume(returning: value)
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldCancelImmediately = state.withLock { current -> Bool in
                    if current.isFinished || Task.isCancelled {
                        current.isFinished = true
                        return true
                    }
                    current.continuation = continuation
                    return false
                }
                if shouldCancelImmediately {
                    continuation.resume(returning: nil)
                    return
                }

                let opTask = Task {
                    let value = await operation()
                    finish(value, false)
                }
                let timerTask = Task {
                    do {
                        try await Task.sleep(for: .seconds(timeoutSeconds))
                        finish(nil, true)
                    } catch {
                        // Cancelled because operation completed or outer task was cancelled.
                    }
                }

                let alreadyFinished = state.withLock { current -> Bool in
                    if current.isFinished {
                        return true
                    }
                    current.operationTask = opTask
                    current.timeoutTask = timerTask
                    return false
                }
                if alreadyFinished {
                    opTask.cancel()
                    timerTask.cancel()
                }
            }
        } onCancel: {
            finish(nil, true)
        }
    }
}
