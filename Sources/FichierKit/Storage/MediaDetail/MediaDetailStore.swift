//
//  MediaDetailStore.swift
//  FichierKit
//
//

import Foundation
import Observation
import AVFoundation
import Wappn
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(Photos)
import Photos
#endif

/// Thread-safe coordinator and memory cache providing lightweight, non-blocking media metadata
/// descriptors (video duration, image frame dimensions, and PDF page counts) for list and grid cells.
@Observable
@MainActor
public final class MediaDetailStore {
    /// Shared singleton instance.
    public static let shared = MediaDetailStore()

    /// Reactive revision counter incremented on every cache registration or eviction to notify observing views.
    public private(set) var revision: Int = 0

    /// In-memory cache holding resolved detail strings keyed by item ID.
    private let cache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 2000
        return c
    }()

    /// Coordinates concurrent in-flight detail extraction tasks with subscriber-aware cancellation.
    private let taskCoordinator = MediaDetailTaskCoordinator()

    /// Bounds concurrent remote SMB detail probes so grid cells do not flood `mediaserverd` or SMB.
    private let smbProbeLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 1)

    /// Disk persistence actor for resolved durations, resolutions, and page counts.
    private let diskStore: MediaDetailDiskStore

    /// In-memory mirror of persisted detail strings keyed by `MediaDetailDiskStore.persistenceKey(for:)`.
    private var persistedDetails: [String: String]

    /// Session write-order (FIFO) key queue for bounded eviction of `persistedDetails`
    /// (cold-start order reflects the loaded JSON dictionary snapshot).
    private var persistedKeyOrder: [String]

    /// Keys that failed or timed out during this session so folder re-entries don't repeatedly re-probe them.
    private var failedKeys: Set<String> = []

    /// Coalesces dictionary snapshots on `@MainActor` during rapid scroll registration bursts.
    private var pendingDiskSaveTask: Task<Void, Never>?

    /// Tracks whether `persistedDetails` has unflushed modifications.
    private var hasPendingDiskSave = false

    /// Maximum coalesce window before flushing dirty detail updates to disk.
    private let persistDelay: Duration
    /// Indicates whether active video playback is running, pausing new remote SMB detail probes.
    public private(set) var isPlaybackActive: Bool = false

    /// Cancels the currently active remote SMB probe when playback starts.
    private var activeSMBProbeCancel: (@Sendable () -> Void)?

    public init(diskFileURL: URL? = nil, persistDelay: Duration = .milliseconds(800)) {
        self.diskStore = MediaDetailDiskStore(fileURL: diskFileURL)
        self.persistDelay = persistDelay
        let loaded = MediaDetailDiskStore.loadSnapshot(from: diskFileURL)
        self.persistedDetails = loaded
        self.persistedKeyOrder = Array(loaded.keys)
    }

    /// Updates whether video playback is currently active so remote SMB detail probes yield to playback.
    public func setPlaybackActive(_ active: Bool) {
        isPlaybackActive = active
        if active {
            activeSMBProbeCancel?()
            activeSMBProbeCancel = nil
        }
    }

    private func setActiveSMBProbeCancel(_ cancel: (@Sendable () -> Void)?) {
        if isPlaybackActive {
            cancel?()
            activeSMBProbeCancel = nil
            return
        }
        activeSMBProbeCancel = cancel
    }

    // MARK: - Synchronous Cache Access

    /// Returns the cached media detail string immediately if available in memory.
    public func cachedDetail(for itemID: String) -> String? {
        cache.object(forKey: itemID as NSString) as String?
    }

    /// Returns the cached media detail string from memory or persisted disk cache, promoting disk hits to memory.
    public func cachedDetail(for item: MediaSourceItem) -> String? {
        if let inMemory = cachedDetail(for: item.id) {
            return inMemory
        }
        let diskKey = MediaDetailDiskStore.persistenceKey(for: item)
        if let persisted = persistedDetails[diskKey] {
            cache.setObject(persisted as NSString, forKey: item.id as NSString)
            return persisted
        }
        return nil
    }

    /// Returns the pixel resolution (width * height) if resolved and cached for the item ID.
    public func resolution(for itemID: String) -> Int? {
        guard let (w, h) = dimensions(for: itemID), w > 0, h > 0 else { return nil }
        let (res, overflow) = w.multipliedReportingOverflow(by: h)
        return overflow ? nil : res
    }

    /// Returns the pixel width and height if resolved and cached for the item ID.
    public func dimensions(for itemID: String) -> (width: Int, height: Int)? {
        cachedDetail(for: itemID).flatMap(MediaFormatHelper.parseDimensions)
    }

    /// Returns the duration in seconds if resolved and cached for the item ID.
    public func duration(for itemID: String) -> Double? {
        cachedDetail(for: itemID).flatMap(MediaFormatHelper.parseDuration)
    }

    /// Stores a resolved media detail descriptor in the in-memory cache and notifies observers only on change.
    public func registerDetail(_ detail: String, for itemID: String) {
        guard !detail.isEmpty else { return }
        let key = itemID as NSString
        let previous = cache.object(forKey: key) as String?
        cache.setObject(detail as NSString, forKey: key)
        if previous != detail {
            revision &+= 1
        }
    }

    /// Registers a resolved media detail descriptor in memory and persists it to disk with bounded FIFO eviction.
    public func registerAndPersistDetail(_ detail: String, for item: MediaSourceItem) {
        guard !detail.isEmpty else { return }
        let diskKey = MediaDetailDiskStore.persistenceKey(for: item)
        registerDetail(detail, for: item.id)
        failedKeys.remove(diskKey)

        if persistedDetails[diskKey] == detail {
            return
        }
        if persistedDetails[diskKey] == nil {
            persistedKeyOrder.append(diskKey)
        }
        persistedDetails[diskKey] = detail
        while persistedDetails.count > MediaDetailDiskStore.maxPersistedEntries,
              let evictedKey = persistedKeyOrder.first {
            persistedKeyOrder.removeFirst()
            persistedDetails.removeValue(forKey: evictedKey)
        }
        hasPendingDiskSave = true
        schedulePersistedSnapshotSave()
    }

    private func schedulePersistedSnapshotSave() {
        guard pendingDiskSaveTask == nil else { return }
        let delay = persistDelay
        pendingDiskSaveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.flush()
        }
    }

    /// Immediately persists any pending detail snapshot to disk (no-op if clean).
    public func flush() async {
        pendingDiskSaveTask?.cancel()
        pendingDiskSaveTask = nil
        guard hasPendingDiskSave else { return }
        hasPendingDiskSave = false
        let snapshot = persistedDetails
        await diskStore.writeNow(snapshot)
    }

    /// Clears all cached media detail records from memory and disk.
    public func clearCache() {
        pendingDiskSaveTask?.cancel()
        pendingDiskSaveTask = nil
        hasPendingDiskSave = false
        cache.removeAllObjects()
        persistedDetails.removeAll()
        persistedKeyOrder.removeAll()
        failedKeys.removeAll()
        revision &+= 1
        Task { [diskStore] in
            await diskStore.clear()
        }
    }

    // MARK: - Asynchronous Resolution

    /// Resolves and returns a human-readable media detail string (video time, image dimensions, or PDF page count).
    ///
    /// Executes lightweight, zero-decode operations (EXIF header parse, PDF catalog count, or moov atom duration)
    /// without consuming significant CPU or blocking scrolling performance.
    public func resolveDetail(
        for item: MediaSourceItem,
        resolver: (any MediaSourceResolverProtocol)? = nil
    ) async -> String? {
        if let cached = cachedDetail(for: item) {
            return cached
        }
        let diskKey = MediaDetailDiskStore.persistenceKey(for: item)
        if failedKeys.contains(diskKey) {
            return nil
        }

        let itemID = item.id
        let coordinator = taskCoordinator
        let (token, task) = await coordinator.task(for: itemID) { [weak self] in
            guard let self else { return nil }
            return await self.performResolution(for: item, resolver: resolver)
        }

        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task {
                await coordinator.cancelSubscriber(for: itemID, token: token)
            }
        }

        await coordinator.finish(for: itemID, token: token)

        if let result, !result.isEmpty {
            registerAndPersistDetail(result, for: item)
        } else if !Task.isCancelled, !isPlaybackActive, !shouldSkipFailureSuppression(for: item) {
            failedKeys.insert(diskKey)
        }

        return result
    }

    /// Transient or resolver-dependent SMB items should remain retryable rather than poisoned for the entire session.
    private func shouldSkipFailureSuppression(for item: MediaSourceItem) -> Bool {
        if item.localURL != nil || item.phAssetIdentifier != nil {
            return false
        }
        return item.smbShare != nil && item.smbPath != nil
    }
    // MARK: - Internal Resolution Logic

    private func performResolution(
        for item: MediaSourceItem,
        resolver: (any MediaSourceResolverProtocol)?
    ) async -> String? {
        guard !Task.isCancelled, item.type != .folder else { return nil }

        // 1. PhotoKit Library Asset (instantaneous metadata lookup)
        #if canImport(Photos)
        if let phID = item.phAssetIdentifier {
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [phID], options: nil)
            if let asset = fetch.firstObject {
                if asset.mediaType == .video {
                    return MediaFormatHelper.formatDuration(asset.duration)
                } else if asset.mediaType == .image {
                    return MediaFormatHelper.formatDimensions(width: asset.pixelWidth, height: asset.pixelHeight)
                }
            }
            return nil
        }
        #endif

        // 2. Local File URL (header-only parses)
        if let localURL = item.localURL {
            return await resolveLocalURLDetail(url: localURL, name: item.name)
        }

        // 3. Remote SMB Item
        return await resolveRemoteSMBDetail(for: item, resolver: resolver)
    }

    private func resolveLocalURLDetail(url: URL, name: String) async -> String? {
        guard !Task.isCancelled else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()

        if SupportedMediaTypes.isVideo(extension: ext) || SupportedMediaTypes.isNativeAudio(extension: ext) {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
            if let dur = try? await asset.load(.duration).seconds, dur > 0 {
                return MediaFormatHelper.formatDuration(dur)
            }
        } else if SupportedMediaTypes.isImage(extension: ext) {
            return await Self.parseLocalImageDimensions(url: url)
        }

        return nil
    }

    private func resolveRemoteSMBDetail(
        for item: MediaSourceItem,
        resolver: (any MediaSourceResolverProtocol)?
    ) async -> String? {
        guard !isPlaybackActive, !Task.isCancelled else { return nil }
        guard let sourceID = item.sourceID,
              item.smbShare != nil,
              item.smbPath != nil else {
            return nil
        }

        let effectiveResolver = resolver ?? DefaultMediaSourceResolver.shared
        guard let sharesSource = await effectiveResolver.resolve(sourceID: sourceID) as? SharesMediaSource else {
            return nil
        }

        let ext = (item.name as NSString).pathExtension.lowercased()
        let isImage = SupportedMediaTypes.isImage(extension: ext)
        guard isImage
            || (SupportedMediaTypes.isVideo(extension: ext) && !SupportedMediaTypes.isExtendedVideo(extension: ext))
            || SupportedMediaTypes.isNativeAudio(extension: ext) else {
            return nil
        }

        // Let visible video thumbnails finish before opening a separate AVURLAsset stream on SMB:shared,
        // so thumbnails don't contend on the serialized connection and their extracted duration can be reused.
        if !isImage {
            await ThumbnailPrefetchCoordinator.shared.waitUntilIdleForBackground()
            guard !isPlaybackActive, !Task.isCancelled else { return nil }
            if let cached = cachedDetail(for: item) {
                return cached
            }
        }

        return try? await smbProbeLimiter.withPermit { [weak self] in
            guard let self, !Task.isCancelled else { return nil }
            let playbackActive = await MainActor.run { self.isPlaybackActive }
            guard !playbackActive else { return nil }
            return await Self.performRemoteSMBProbe(
                item: item,
                sharesSource: sharesSource,
                ext: ext,
                onRegisterCancel: { [weak self] cancel in
                    await MainActor.run {
                        self?.setActiveSMBProbeCancel(cancel)
                    }
                }
            )
        }
    }

    private nonisolated static func performRemoteSMBProbe(
        item: MediaSourceItem,
        sharesSource: SharesMediaSource,
        ext: String,
        onRegisterCancel: @Sendable ((@Sendable () -> Void)?) async -> Void
    ) async -> String? {
        guard !Task.isCancelled,
              let share = item.smbShare,
              let path = item.smbPath else {
            return nil
        }

        if SupportedMediaTypes.isImage(extension: ext) {
            // Read initial 64 KB prefix; if EXIF/ICC/XMP headers exceed it, append only the next 192 KB via range read.
            let initialLimit: Int64 = 65_536
            let extendedDelta: Int = 196_608
            var prefix: Data
            do {
                prefix = try await sharesSource.client.readFileData(
                    share: share,
                    path: path,
                    maxBytes: initialLimit
                )
            } catch {
                logw("Failed to read image header prefix for \(FichierKitLog.redacted(path)): \(error.localizedDescription)")
                return nil
            }
            guard !prefix.isEmpty, !Task.isCancelled else { return nil }
            if let dimensions = await Self.parsePrefixImageDimensions(data: prefix) {
                return dimensions
            }

            let mayHaveMoreBytes = Int64(prefix.count) == initialLimit && (item.size == 0 || item.size > initialLimit)
            guard mayHaveMoreBytes, !Task.isCancelled else { return nil }

            do {
                let extra = try await sharesSource.client.readMediaRange(
                    share: share,
                    path: path,
                    offset: Int64(prefix.count),
                    length: extendedDelta
                )
                guard !extra.isEmpty, !Task.isCancelled else { return nil }
                prefix.append(extra)
                return await Self.parsePrefixImageDimensions(data: prefix)
            } catch {
                logw("Failed to read extended image header for \(FichierKitLog.redacted(path)): \(error.localizedDescription)")
                return nil
            }
        } else if (SupportedMediaTypes.isVideo(extension: ext) && !SupportedMediaTypes.isExtendedVideo(extension: ext))
            || SupportedMediaTypes.isNativeAudio(extension: ext) {
            // Fast AVURLAsset probe over SMBAVAssetResourceLoaderDelegate with 6.0s timeout
            let streamURL = SMBAVAssetResourceLoaderDelegate.makeStreamURL(fileName: item.name)
            let delegate = SMBAVAssetResourceLoaderDelegate(
                client: sharesSource.client,
                share: share,
                path: path,
                fileName: item.name,
                fileSize: item.size
            )
            let asset = AVURLAsset(url: streamURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
            asset.resourceLoader.setDelegate(delegate, queue: FichierResourceLoaderQueue.shared)
            await onRegisterCancel {
                delegate.cancelAll()
                asset.cancelLoading()
            }

            defer {
                delegate.cancelAll()
                asset.cancelLoading()
                asset.resourceLoader.setDelegate(nil, queue: nil)
            }

            let dur: Double? = await SMBVideoThumbnailLoader.cancelAVWithTimeout(
                timeoutSeconds: 6.0,
                onAbort: {
                    delegate.cancelAll()
                    asset.cancelLoading()
                },
                operation: {
                    try? await asset.load(.duration).seconds
                }
            )
            await onRegisterCancel(nil)
            withExtendedLifetime(delegate) {}

            if let dur, dur > 0 {
                return MediaFormatHelper.formatDuration(dur)
            }
        }

        return nil
    }

    // MARK: - Non-isolated Background Image Parsers

    private nonisolated static func parseLocalImageDimensions(url: URL) async -> String? {
        guard !Task.isCancelled else { return nil }
        #if canImport(ImageIO)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return extractImageDimensions(from: CGImageSourceCreateWithURL(url as CFURL, options))
        #else
        return nil
        #endif
    }

    private nonisolated static func parsePrefixImageDimensions(data: Data) async -> String? {
        guard !Task.isCancelled else { return nil }
        #if canImport(ImageIO)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return extractImageDimensions(from: CGImageSourceCreateWithData(data as CFData, options))
        #else
        return nil
        #endif
    }

    #if canImport(ImageIO)
    private nonisolated static func extractImageDimensions(from source: CGImageSource?) -> String? {
        guard let source,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else {
            return nil
        }
        return MediaFormatHelper.formatDimensions(width: w, height: h)
    }
    #endif
}
