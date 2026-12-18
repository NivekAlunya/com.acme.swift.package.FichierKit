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
    public static let standardMaxDimension: CGFloat = 560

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

        let request = SMBVideoThumbnailRequest(
            share: share,
            path: path,
            fileName: fileName,
            fileSize: fileSize,
            maxDimension: maxDimension,
            cacheKey: cacheKey,
            itemID: itemID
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
        return MediaCacheManager.shared
            .thumbnailURLs(
                for: share,
                path: normalizedPath,
                name: resolvedName,
                size: fileSize,
                modifiedDate: modifiedDate,
                isVideo: true,
                dimension: maxDimension,
                connectionID: sourceID
            )
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Checks if a thumbnail is already cached in memory or on disk for a local video file URL.
    public func hasCachedLocalThumbnail(url: URL, targetSize: CGSize) -> Bool {
        let maxDimension = Self.canonicalDimension(for: targetSize)
        let standardizedPath = url.standardizedFileURL.path
        let cacheKey = "local|\(standardizedPath)|vidthumb|\(Int(maxDimension))"
        if cachedThumbnail(forKey: cacheKey) != nil {
            return true
        }
        return MediaCacheManager.shared
            .thumbnailURLs(for: "", path: standardizedPath, dimension: maxDimension)
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func storeThumbnail(_ image: UIImage, forKey key: String) {
        let estimatedCost = Int(image.size.width * image.size.height * 4)
        thumbnailCache.setObject(image, forKey: key as NSString, cost: max(1, estimatedCost))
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
                itemID: itemID
            )
            if let nativeImage = await extractWithSMBAVFoundation(
                client: client,
                request: request,
                timeoutSeconds: 5.0,
                sampleAttempt: sampleAttempt,
                onRegisterCancel: onRegisterCancel
            ) {
                return nativeImage
            }
            guard !Task.isCancelled else { return nil }
            return await extractWithDirectSMBVLC(
                server: server, password: password, share: share, path: path,
                maxDimension: maxDimension, sampleAttempt: sampleAttempt
            )
        }
        return await extractWithDirectSMBVLC(
            server: server, password: password, share: share, path: path,
            maxDimension: maxDimension, sampleAttempt: sampleAttempt
        )
    }

    // MARK: - Frame Extraction Pipeline

    private nonisolated static func canonicalDimension(for targetSize: CGSize) -> CGFloat {
        let requested = max(targetSize.width, targetSize.height)
        return requested > standardMaxDimension ? min(800, requested) : standardMaxDimension
    }

    private nonisolated static func fileExtension(fileName: String, fallbackPath: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty {
            return ext
        }
        return (fallbackPath as NSString).pathExtension.lowercased()
    }

    private nonisolated static func extractLocalThumbnail(
        from url: URL,
        fileExtension: String,
        maxDimension: CGFloat,
        itemID: String? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        if SupportedMediaTypes.isExtendedVideo(extension: fileExtension) {
            if let vlcImage = await extractWithVLC(from: url, maxDimension: maxDimension) {
                return vlcImage
            }
            guard !Task.isCancelled else { return nil }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
            return await extractWithAVFoundation(asset: asset, maxDimension: maxDimension, timeoutSeconds: 8.0, itemID: itemID)
        } else {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
            if let avImage = await extractWithAVFoundation(asset: asset, maxDimension: maxDimension, timeoutSeconds: 5.0, itemID: itemID) {
                return avImage
            }
            guard !Task.isCancelled else { return nil }
            return await extractWithVLC(from: url, maxDimension: maxDimension)
        }
    }

    private nonisolated static func extractWithSMBAVFoundation(
        client: any SMBClientProtocol,
        request: SMBVideoThumbnailRequest,
        timeoutSeconds: Double,
        sampleAttempt: Int = 0,
        onRegisterCancel: (@Sendable ((@Sendable () -> Void)?) async -> Void)? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled, request.fileSize > 0 else { return nil }

        let streamURL = SMBAVAssetResourceLoaderDelegate.makeStreamURL(fileName: request.fileName)
        let delegate = SMBAVAssetResourceLoaderDelegate(
            client: client,
            share: request.share,
            path: request.path,
            fileName: request.fileName,
            fileSize: request.fileSize
        )
        let asset = AVURLAsset(url: streamURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        asset.resourceLoader.setDelegate(delegate, queue: FichierResourceLoaderQueue.shared)
        await onRegisterCancel? {
            delegate.cancelAll()
            asset.cancelLoading()
        }

        defer {
            delegate.cancelAll()
            asset.cancelLoading()
            asset.resourceLoader.setDelegate(nil, queue: nil)
        }

        let result = await withTaskCancellationHandler {
            await extractWithAVFoundation(
                asset: asset,
                maxDimension: request.maxDimension,
                timeoutSeconds: timeoutSeconds,
                itemID: request.itemID,
                sampleAttempt: sampleAttempt,
                onAbort: {
                    delegate.cancelAll()
                    asset.cancelLoading()
                }
            )
        } onCancel: {
            delegate.cancelAll()
            asset.cancelLoading()
        }
        await onRegisterCancel?(nil)
        // AVURLAsset only holds the resource-loader delegate weakly; keep delegate alive until extraction finishes.
        withExtendedLifetime(delegate) {}
        return result
    }

    private nonisolated static func extractWithDirectSMBVLC(
        server: SavedSMBConnection?,
        password: String,
        share: String,
        path: String,
        maxDimension: CGFloat,
        sampleAttempt: Int = 0
    ) async -> UIImage? {
        guard !Task.isCancelled, let server else { return nil }
        guard let smbURL = VLCPlaybackOptions.makeSMBURL(
            host: server.host,
            share: share,
            relativePath: path
        ) else {
            return nil
        }

        let options = VLCPlaybackOptions(
            username: server.username,
            password: password
        )

        return await extractWithVLC(
            from: smbURL,
            maxDimension: maxDimension,
            sampleAttempt: sampleAttempt,
            options: options
        )
    }

    private nonisolated static func extractWithAVFoundation(
        asset: AVURLAsset,
        maxDimension: CGFloat,
        timeoutSeconds: Double,
        itemID: String? = nil,
        sampleAttempt: Int = 0,
        onAbort: (@Sendable () -> Void)? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        // Race the extraction against a timeout: AVFoundation can hang indefinitely on files it
        // cannot parse over a custom loader. The first child to finish wins and the other is
        // cancelled. `onAbort` additionally cancels in-flight SMB reads so the socket is freed.
        return await cancelAVWithTimeout(timeoutSeconds: timeoutSeconds, onAbort: onAbort) {
            await renderAVAssetFrame(
                asset: asset,
                maxDimension: maxDimension,
                itemID: itemID,
                sampleAttempt: sampleAttempt
            )
        }
    }

    private nonisolated static func renderAVAssetFrame(
        asset: AVURLAsset,
        maxDimension: CGFloat,
        itemID: String? = nil,
        sampleAttempt: Int = 0
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let durationSeconds = try? await asset.load(.duration).seconds
        guard !Task.isCancelled else { return nil }

        if let durationSeconds, durationSeconds > 0, let itemID {
            let durFormatted = MediaFormatHelper.formatDuration(durationSeconds)
            Task { @MainActor in
                MediaDetailStore.shared.registerDetail(durFormatted, for: itemID)
            }
        }

        let (targetTime, toleranceBefore, toleranceAfter) = resolveSampleTiming(
            durationSeconds: durationSeconds,
            sampleAttempt: sampleAttempt
        )

        let sendableGenerator = SendableAVAssetImageGenerator(asset: asset)
        let generator = sendableGenerator.generator
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        generator.requestedTimeToleranceBefore = toleranceBefore
        generator.requestedTimeToleranceAfter = toleranceAfter

        if let (cgImage, _) = await withTaskCancellationHandler(operation: {
            try? await generator.image(at: targetTime)
        }, onCancel: {
            sendableGenerator.cancelAll()
        }) {
            return UIImage(cgImage: cgImage)
        }

        guard !Task.isCancelled, targetTime > .zero else {
            return nil
        }

        // Fallback when the preferred time cannot be decoded (e.g. file shorter than reported):
        // accept any nearby keyframe at the very start.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        if let (cgImage, _) = await withTaskCancellationHandler(operation: {
            try? await generator.image(at: .zero)
        }, onCancel: {
            sendableGenerator.cancelAll()
        }) {
            return UIImage(cgImage: cgImage)
        }

        return nil
    }

    /// Picks the frame to sample and asymmetric tolerances: tight `before` tolerance prevents
    /// snapping back to black intro keyframes at `t = 0`, while generous `after` tolerance lets
    /// AVFoundation snap forward to a nearby keyframe quickly.
    ///
    /// On manual retry (`sampleAttempt > 0`), cycles across 25% / 50% / 75% / 10% of the video
    /// so tapping "Retry Preview" on a black scene samples a different part of the video.
    private nonisolated static func resolveSampleTiming(
        durationSeconds: Double?,
        sampleAttempt: Int = 0
    ) -> (CMTime, CMTime, CMTime) {
        if sampleAttempt > 0 {
            let fractions = [0.25, 0.50, 0.75, 0.10]
            let fraction = fractions[(sampleAttempt - 1) % fractions.count]
            if let durationSeconds, durationSeconds.isFinite, !durationSeconds.isNaN, durationSeconds > 1.0 {
                let targetSeconds = max(1.0, min(durationSeconds - 0.5, durationSeconds * fraction))
                let beforeSeconds = min(1.5, targetSeconds * 0.25)
                return (
                    CMTime(seconds: targetSeconds, preferredTimescale: 600),
                    CMTime(seconds: beforeSeconds, preferredTimescale: 600),
                    CMTime(seconds: 3.0, preferredTimescale: 600)
                )
            }
            let fallbackTargets = [25.0, 45.0, 5.0, 10.0]
            let targetSeconds = fallbackTargets[(sampleAttempt - 1) % fallbackTargets.count]
            return (
                CMTime(seconds: targetSeconds, preferredTimescale: 600),
                CMTime(seconds: 1.5, preferredTimescale: 600),
                CMTime(seconds: 3.0, preferredTimescale: 600)
            )
        }

        guard let durationSeconds, durationSeconds.isFinite, !durationSeconds.isNaN, durationSeconds > 0 else {
            return (
                CMTime(seconds: 30.0, preferredTimescale: 600),
                CMTime(seconds: 1.5, preferredTimescale: 600),
                CMTime(seconds: 3.0, preferredTimescale: 600)
            )
        }

        if durationSeconds >= 60.0 {
            return (
                CMTime(seconds: 30.0, preferredTimescale: 600),
                CMTime(seconds: 1.5, preferredTimescale: 600),
                CMTime(seconds: 3.0, preferredTimescale: 600)
            )
        } else if durationSeconds > 1.0 {
            return (
                CMTime(seconds: 1.0, preferredTimescale: 600),
                CMTime(seconds: 0.5, preferredTimescale: 600),
                CMTime(seconds: 2.0, preferredTimescale: 600)
            )
        } else {
            return (.zero, .positiveInfinity, .positiveInfinity)
        }
    }

    private nonisolated static func extractWithVLC(
        from url: URL,
        maxDimension: CGFloat,
        sampleAttempt: Int = 0,
        options: VLCPlaybackOptions? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let vlcPositions: [Float] = [0.10, 0.25, 0.50, 0.75]
        let snapshotPosition = sampleAttempt > 0 ? vlcPositions[sampleAttempt % vlcPositions.count] : 0.10

        if let thumb = await VLCVideoThumbnailActor.shared.generateThumbnail(
            from: url,
            maxDimension: maxDimension,
            snapshotPosition: snapshotPosition,
            timeoutSeconds: 6.0,
            options: options
        ) {
            return thumb
        }

        guard !Task.isCancelled else { return nil }

        return await VLCVideoThumbnailActor.shared.generateThumbnail(
            from: url,
            maxDimension: maxDimension,
            snapshotPosition: 0.0,
            timeoutSeconds: 4.0,
            options: options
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
