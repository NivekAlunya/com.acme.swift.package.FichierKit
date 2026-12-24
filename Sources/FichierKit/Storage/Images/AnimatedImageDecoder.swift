//
//  AnimatedImageDecoder.swift
//  FichierKit
//

#if canImport(UIKit)
import UIKit
import ImageIO

/// High-performance decoder converting multi-frame animated image data (GIF, animated WebP, and APNG) into animated `UIImage` instances.
///
/// ### Architecture & ImageIO Deep-Dive
/// - Standard `UIImage(data:)` only renders the first frame of multi-frame animated image assets.
/// - This decoder iterates through `CGImageSourceGetCount`, extracts individual frame bitmaps, and reads
///   unclamped frame delays from the underlying ImageIO metadata dictionaries (`kCGImagePropertyGIFDictionary`
///   and `kCGImagePropertyWebPDictionary`).
/// - Marked `nonisolated public enum: Sendable` for concurrent execution across background decoding tasks.
nonisolated public enum AnimatedImageDecoder: Sendable {
    /// Default maximum pixel dimension for any decoded static or animated frame.
    public static let defaultMaxPixelSize: CGFloat = 2048

    /// Default maximum number of frames retained from an animated image.
    public static let defaultMaxFrames: Int = 120

    /// Default decoded RGBA byte budget across all retained frames (64 MB).
    public static let defaultMaxTotalDecodedBytes: Int = 64 * 1024 * 1024

    /// Decodes image data with bounded downsampling and frame/byte budgets, returning an animated `UIImage`
    /// if multiple frames are present, or a downsampled static `UIImage`.
    ///
    /// ### Complex Code Breakdown:
    /// - **Single-Frame Short-Circuit**: Checks `CGImageSourceGetCount(source) == 1` and decodes via ImageIO thumbnailing.
    /// - **Frame & Memory Budget**: Caps retained frame count to `maxFrames` and computes a pixel bound from frame 0
    ///   dimensions so total uncompressed RGBA stays within `maxTotalDecodedBytes`.
    /// - **Duration Preservation**: Aggregates delays across all original frames so frame-strided animations keep
    ///   their original playback speed.
    ///
    /// - Parameters:
    ///   - data: Raw encoded image bytes.
    ///   - maxPixelSize: Maximum pixel dimension on the longest edge of each decoded frame.
    ///   - maxFrames: Maximum number of animation frames retained (evenly sampled if exceeded).
    ///   - maxTotalDecodedBytes: Maximum estimated uncompressed RGBA byte budget across all retained frames.
    /// - Returns: A bounded animated `UIImage`, a downsampled static `UIImage`, or `nil` on invalid data.
    nonisolated public static func decode(
        from data: Data,
        maxPixelSize: CGFloat = defaultMaxPixelSize,
        maxFrames: Int = defaultMaxFrames,
        maxTotalDecodedBytes: Int = defaultMaxTotalDecodedBytes
    ) -> UIImage? {
        guard !data.isEmpty, maxPixelSize > 0, maxFrames > 0, maxTotalDecodedBytes > 0 else {
            return nil
        }

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }

        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            return nil
        }

        if count == 1 {
            return createDownsampledImage(from: source, at: 0, maxPixelSize: maxPixelSize)
        }

        let budget = computeFrameBudget(
            source: source,
            frameCount: count,
            requestedMaxPixelSize: maxPixelSize,
            maxFrames: maxFrames,
            maxTotalDecodedBytes: maxTotalDecodedBytes
        )
        let sampledIndices = strideIndices(count: count, maxSamples: budget.targetFrames)

        var totalDuration: Double = 0
        for index in 0..<count {
            totalDuration += getFrameDuration(from: source, at: index)
        }

        var images: [UIImage] = []
        images.reserveCapacity(sampledIndices.count)

        for index in sampledIndices {
            autoreleasepool {
                if let frame = createDownsampledImage(
                    from: source,
                    at: index,
                    maxPixelSize: budget.effectiveMaxPixelSize
                ) {
                    images.append(frame)
                }
            }
        }

        guard !images.isEmpty else {
            return nil
        }
        if images.count == 1 {
            return images[0]
        }

        let duration = totalDuration <= 0 ? Double(count) * 0.1 : totalDuration
        return UIImage.animatedImage(with: images, duration: duration) ?? images[0]
    }

    nonisolated private static func createDownsampledImage(
        from source: CGImageSource,
        at index: Int,
        maxPixelSize: CGFloat
    ) -> UIImage? {
        let clampedMaxPixel = max(1, maxPixelSize.rounded(.down))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: clampedMaxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    nonisolated private static func computeFrameBudget(
        source: CGImageSource,
        frameCount: Int,
        requestedMaxPixelSize: CGFloat,
        maxFrames: Int,
        maxTotalDecodedBytes: Int
    ) -> (targetFrames: Int, effectiveMaxPixelSize: CGFloat) {
        let targetFrames = max(1, min(frameCount, maxFrames))
        let bytesPerFrameBudget = max(4, Double(maxTotalDecodedBytes) / Double(targetFrames))

        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let rawHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              rawWidth > 0, rawHeight > 0 else {
            let squareSide = floor(sqrt(bytesPerFrameBudget / 4.0))
            return (targetFrames, max(1, min(requestedMaxPixelSize, squareSide)))
        }

        let longestEdge = max(rawWidth, rawHeight)
        let cappedLongest = min(longestEdge, Double(requestedMaxPixelSize))
        let initialScale = cappedLongest / longestEdge
        let scaledWidth = rawWidth * initialScale
        let scaledHeight = rawHeight * initialScale
        let estimatedFrameBytes = scaledWidth * scaledHeight * 4.0

        guard estimatedFrameBytes > bytesPerFrameBudget else {
            return (targetFrames, max(1, CGFloat(cappedLongest)))
        }

        let shrinkFactor = sqrt(bytesPerFrameBudget / estimatedFrameBytes)
        let effectiveMax = max(1, floor(cappedLongest * shrinkFactor))
        return (targetFrames, CGFloat(effectiveMax))
    }

    nonisolated private static func strideIndices(count: Int, maxSamples: Int) -> [Int] {
        guard count > 0, maxSamples > 0 else { return [] }
        guard count > maxSamples else { return Array(0..<count) }
        if maxSamples == 1 { return [0] }

        let step = Double(count - 1) / Double(maxSamples - 1)
        return (0..<maxSamples).map { Int((Double($0) * step).rounded()) }
    }
    
    /// Extracts the display delay duration (in seconds) for a specific frame index from GIF or WebP property dictionaries.
    ///
    /// Prefers `kCGImagePropertyGIFUnclampedDelayTime` over `kCGImagePropertyGIFDelayTime` to avoid legacy 100ms browser clamp limits.
    ///
    /// - Parameters:
    ///   - source: The initialized `CGImageSource` reference.
    ///   - index: The zero-based frame index.
    /// - Returns: The frame duration in seconds (defaults to `0.1s`).
    nonisolated private static func getFrameDuration(from source: CGImageSource, at index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        
        // GIF Frame Delay (prefer unclamped time to preserve high-framerate animations)
        if let gifDict = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }
            if let delay = gifDict[kCGImagePropertyGIFDelayTime] as? Double, delay > 0 {
                return delay
            }
        }
        
        // WebP Frame Delay
        if let webpDict = properties[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webpDict[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }
            if let delay = webpDict[kCGImagePropertyWebPDelayTime] as? Double, delay > 0 {
                return delay
            }
        }
        
        return 0.1
    }
}
#endif
