//
//  SMBVideoThumbnailLoader+FrameExtraction.swift
//  FichierKit
//

import Foundation
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
extension SMBVideoThumbnailLoader {
    // MARK: - Frame Extraction Pipeline

    nonisolated static func canonicalDimension(for targetSize: CGSize) -> CGFloat {
        let requested = max(targetSize.width, targetSize.height)
        return requested > standardMaxDimension ? min(800, requested) : standardMaxDimension
    }

    nonisolated static func fileExtension(fileName: String, fallbackPath: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty {
            return ext
        }
        return (fallbackPath as NSString).pathExtension.lowercased()
    }

    nonisolated static func extractLocalThumbnail(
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

    nonisolated static func extractWithSMBAVFoundation(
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
                sourceItem: request.sourceItem,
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

    nonisolated static func registerResolvedDuration(
        _ durationSeconds: Double,
        itemID: String?,
        sourceItem: MediaSourceItem? = nil
    ) {
        let formatted = MediaFormatHelper.formatDuration(durationSeconds)
        guard !formatted.isEmpty else { return }
        if let sourceItem {
            Task { @MainActor in
                MediaDetailStore.shared.registerAndPersistDetail(formatted, for: sourceItem)
            }
        } else if let itemID {
            Task { @MainActor in
                MediaDetailStore.shared.registerDetail(formatted, for: itemID)
            }
        }
    }

    nonisolated static func extractWithDirectSMBVLC(
        server: SavedSMBConnection?,
        password: String,
        share: String,
        path: String,
        maxDimension: CGFloat,
        sampleAttempt: Int = 0,
        itemID: String? = nil,
        sourceItem: MediaSourceItem? = nil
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

        let onDurationResolved: (@Sendable (Double) -> Void)?
        if itemID != nil || sourceItem != nil {
            onDurationResolved = { durationSeconds in
                Self.registerResolvedDuration(durationSeconds, itemID: itemID, sourceItem: sourceItem)
            }
        } else {
            onDurationResolved = nil
        }

        return await extractWithVLC(
            from: smbURL,
            maxDimension: maxDimension,
            sampleAttempt: sampleAttempt,
            options: options,
            onDurationResolved: onDurationResolved
        )
    }

    nonisolated static func extractWithAVFoundation(
        asset: AVURLAsset,
        maxDimension: CGFloat,
        timeoutSeconds: Double,
        itemID: String? = nil,
        sourceItem: MediaSourceItem? = nil,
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
                sourceItem: sourceItem,
                sampleAttempt: sampleAttempt
            )
        }
    }

    nonisolated static func renderAVAssetFrame(
        asset: AVURLAsset,
        maxDimension: CGFloat,
        itemID: String? = nil,
        sourceItem: MediaSourceItem? = nil,
        sampleAttempt: Int = 0
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let durationSeconds = try? await asset.load(.duration).seconds
        guard !Task.isCancelled else { return nil }

        if let durationSeconds, durationSeconds > 0, itemID != nil || sourceItem != nil {
            Self.registerResolvedDuration(durationSeconds, itemID: itemID, sourceItem: sourceItem)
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
    nonisolated static func resolveSampleTiming(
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

    nonisolated static func extractWithVLC(
        from url: URL,
        maxDimension: CGFloat,
        sampleAttempt: Int = 0,
        options: VLCPlaybackOptions? = nil,
        onDurationResolved: (@Sendable (Double) -> Void)? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let vlcPositions: [Float] = [0.10, 0.25, 0.50, 0.75]
        let snapshotPosition = sampleAttempt > 0 ? vlcPositions[sampleAttempt % vlcPositions.count] : 0.10

        if let thumb = await VLCVideoThumbnailActor.shared.generateThumbnail(
            from: url,
            maxDimension: maxDimension,
            snapshotPosition: snapshotPosition,
            timeoutSeconds: 6.0,
            options: options,
            onDurationResolved: onDurationResolved
        ) {
            return thumb
        }

        guard !Task.isCancelled else { return nil }

        return await VLCVideoThumbnailActor.shared.generateThumbnail(
            from: url,
            maxDimension: maxDimension,
            snapshotPosition: 0.0,
            timeoutSeconds: 4.0,
            options: options,
            onDurationResolved: onDurationResolved
        )
    }
}
#endif
