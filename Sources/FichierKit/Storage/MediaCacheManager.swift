//
//  MediaCacheManager.swift
//  FichierKit
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif
import AVFoundation
import CryptoKit
import Wappn
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(PDFKit) && !os(tvOS)
import PDFKit
#endif

/// Centralized on-disk caching engine managing thumbnail persistence, video stream buffering, and document staging.
///
/// ### Architecture & Concurrency Overview
/// - **Thread Safety & Concurrency**: Conforms to `Sendable` as an immutable coordinator with atomic filesystem operations.
///   Heavy I/O calculations (directory sweeps, eviction, size summation) execute on background detached tasks (`priority: .utility`).
/// - **Universal Master Thumbnail Dimension (440px)**: Employs a single master dimension of 440 px for all cached thumbnails.
///   Whether the user displays List, Compact Grid (120px), Medium Grid (180px), or Large Grid (280px), a single cached file
///   satisfies all views with native CoreGraphics scaling, eliminating duplicate downloads and multiple cache files per photo.
/// - **Dynamic Host Disk Budgeting**: Continuously probes available volume space via `volumeAvailableCapacityForImportantUsageKey`.
///   Under low disk conditions (< 1.5 GB free), cache ceilings automatically contract from 2 GB to 400 MB (videos)
///   and 300 MB to 100 MB (thumbnails) to prevent device storage warnings.
/// - **FIFO / Protected Eviction**: Evicts oldest accessed files first, while strictly shielding currently active URLs (`protectedURLs`).
nonisolated public final class MediaCacheManager: Sendable {
    
    /// Global shared singleton coordinator.
    public static let shared = MediaCacheManager()
    
    /// Underlying system `FileManager` reference.
    var fileManager: FileManager { .default }
    
    /// Isolated actor serializing all background disk mutations, file migrations, and evictions.
    public let diskActor: MediaDiskCacheActor
    
    /// Local directory storing HEIC downsampled thumbnails.
    public let thumbnailsDirectory: URL
    
    /// Local directory caching downloaded video files and streaming buffers.
    public let videosDirectory: URL
    
    /// Local directory staging cached PDF documents.
    public let documentsDirectory: URL
    
    // MARK: - Initialization & Directory Bootstrap
    
    /// Initializes directories inside the user's `CachesDirectory` sandbox with `.completeUntilFirstUserAuthentication` protection.
    ///
    /// Automatically kicks off an asynchronous background maintenance pass to prune orphaned partial downloads.
    public init() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let thumbs = caches.appendingPathComponent("SMBThumbnails", isDirectory: true)
        let vids = caches.appendingPathComponent("SMBVideos", isDirectory: true)
        let docs = caches.appendingPathComponent("SMBDocuments", isDirectory: true)
        
        self.thumbnailsDirectory = thumbs
        self.videosDirectory = vids
        self.documentsDirectory = docs
        self.diskActor = MediaDiskCacheActor.shared
        
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        for directory in [thumbs, vids, docs] {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
            } catch {
                loge("Failed to create cache directory \(directory.lastPathComponent): \(error.localizedDescription)")
            }
        }
        
        Task(priority: .background) { [self] in
            // Defer initial disk sweep so APFS capacity queries don't contend with launch and first scroll.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self.performMaintenanceSweepAsync()
        }
    }
    
    // MARK: - Thumbnail Master Dimension & Format
    
    /// The universal master pixel dimension (longest edge) for all on-disk cached thumbnails (440px).
    public static let standardThumbnailDimension: CGFloat = 440

    /// On-disk thumbnail file extension.
    public static let thumbnailFileExtension: String = "heic"

    /// HEIC lossy compression quality used for persisted thumbnails.
    private static let heicCompressionQuality: CGFloat = 0.68

    /// Caps concurrent HEIC encodes so VideoToolbox / CPU aren't saturated during cold-cache bursts.
    private static let heicEncodeLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 2)
    
    // MARK: - Key Hashing

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// Fast lowercase hexadecimal SHA-256 digest without per-byte `String(format:)` allocations.
    private static func sha256Hex(_ raw: String) -> String {
        let digest = SHA256.hash(data: Data(raw.utf8))
        var bytes = [UInt8]()
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    
    /// Computes a cryptographically stable SHA-256 cache key for an image thumbnail.
    ///
    /// - Parameters:
    ///   - shareName: Name of the SMB share or storage root.
    ///   - path: Canonical path to the file.
    ///   - dimension: Pixel dimension bounding box.
    ///   - connectionID: Connection identifier scoping multi-server configurations.
    /// - Returns: A 64-character lowercase hexadecimal hash string.
    public func cacheKey(for shareName: String, path: String, dimension: CGFloat = MediaCacheManager.standardThumbnailDimension, connectionID: String = "") -> String {
        let raw: String
        if connectionID.isEmpty {
            raw = "\(shareName)::\(path)_\(Int(dimension))"
        } else {
            raw = "\(connectionID)|\(shareName)::\(path)_\(Int(dimension))"
        }
        return Self.sha256Hex(raw)
    }
    
    /// Computes a SHA-256 hash key for a video file cache location.
    ///
    /// - Parameters:
    ///   - shareName: Storage root or share name.
    ///   - path: Canonical path to the video file.
    ///   - connectionID: Scoped connection ID.
    /// - Returns: A 64-character hexadecimal hash string.
    public func videoKey(for shareName: String, path: String, connectionID: String = "") -> String {
        let raw: String
        if connectionID.isEmpty {
            raw = "\(shareName)::\(path)"
        } else {
            raw = "\(connectionID)|\(shareName)::\(path)"
        }
        return Self.sha256Hex(raw)
    }
    
    /// Computes a path-independent SHA-256 cache key from file metadata (`name`, `size`, `modifiedDate`)
    /// so thumbnails survive external file moves across folders on the same share or storage root.
    public func fingerprintKey(
        for shareName: String,
        name: String,
        size: Int64,
        modifiedDate: Date,
        isVideo: Bool = false,
        dimension: CGFloat = MediaCacheManager.standardThumbnailDimension,
        connectionID: String = ""
    ) -> String {
        let modifiedSeconds = Int64(modifiedDate.timeIntervalSince1970)
        let videoTag: String
        #if DEBUG
        videoTag = isVideo ? "_vidstream_v14" : ""
        #else
        videoTag = isVideo ? "_vid" : ""
        #endif
        let raw = "\(connectionID)|\(shareName)::\(name)|\(size)|\(modifiedSeconds)\(videoTag)_\(Int(dimension))"
        return Self.sha256Hex(raw)
    }

    /// Resolves the canonical thumbnail cache key for a path-based item.
    public func thumbnailKey(
        for shareName: String,
        path: String,
        dimension: CGFloat = MediaCacheManager.standardThumbnailDimension,
        connectionID: String = ""
    ) -> String {
        cacheKey(
            for: shareName,
            path: path,
            dimension: dimension,
            connectionID: connectionID
        )
    }

    /// Resolves the thumbnail cache key using a path-independent content fingerprint when `size > 0`
    /// and `modifiedDate != nil`, falling back to a path-based key only when metadata is unavailable.
    public func thumbnailKey(
        for shareName: String,
        path: String,
        name: String,
        size: Int64,
        modifiedDate: Date?,
        isVideo: Bool = false,
        dimension: CGFloat = MediaCacheManager.standardThumbnailDimension,
        connectionID: String = ""
    ) -> String {
        guard size > 0, let modifiedDate, !name.isEmpty else {
            return thumbnailKey(for: shareName, path: path, dimension: dimension, connectionID: connectionID)
        }
        return fingerprintKey(
            for: shareName,
            name: name,
            size: size,
            modifiedDate: modifiedDate,
            isVideo: isVideo,
            dimension: dimension,
            connectionID: connectionID
        )
    }

    /// Resolves the on-disk `.heic` URL for a path-based thumbnail key.
    public func thumbnailURLs(
        for shareName: String,
        path: String,
        dimension: CGFloat = MediaCacheManager.standardThumbnailDimension,
        connectionID: String = ""
    ) -> [URL] {
        let key = thumbnailKey(for: shareName, path: path, dimension: dimension, connectionID: connectionID)
        return [thumbnailURL(for: key)]
    }

    /// Resolves the on-disk `.heic` URL for a thumbnail using its metadata fingerprint when available.
    public func thumbnailURLs(
        for shareName: String,
        path: String,
        name: String,
        size: Int64,
        modifiedDate: Date?,
        isVideo: Bool = false,
        dimension: CGFloat = MediaCacheManager.standardThumbnailDimension,
        connectionID: String = ""
    ) -> [URL] {
        let key = thumbnailKey(
            for: shareName,
            path: path,
            name: name,
            size: size,
            modifiedDate: modifiedDate,
            isVideo: isVideo,
            dimension: dimension,
            connectionID: connectionID
        )
        return [thumbnailURL(for: key)]
    }

    /// Returns the on-disk `.heic` thumbnail URL for `key`.
    private func thumbnailURL(for key: String) -> URL {
        thumbnailsDirectory.appendingPathComponent("\(key).\(Self.thumbnailFileExtension)")
    }

    // MARK: - Thumbnail Disk Cache Operations

    #if canImport(UIKit)
    /// Synchronously retrieves a cached `.heic` thumbnail image from disk.
    ///
    /// - Parameter key: The primary SHA-256 key.
    /// - Returns: Decoded `UIImage`, or `nil` if not cached.
    public func getThumbnail(for key: String) -> UIImage? {
        let fileURL = thumbnailURL(for: key)
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }
    #endif

    /// Checks whether a cached `.heic` thumbnail file exists on local disk for the given key.
    ///
    /// - Parameter key: The SHA-256 cache key.
    /// - Returns: `true` if the thumbnail file is present; `false` otherwise.
    public func hasThumbnail(for key: String) -> Bool {
        fileManager.fileExists(atPath: thumbnailURL(for: key).path)
    }

    #if canImport(UIKit)
    /// Asynchronously retrieves a cached `.heic` thumbnail from disk off the caller's executor via `MediaDiskCacheActor`.
    public func getThumbnailAsync(for key: String) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let data = await diskActor.readData(from: thumbnailURL(for: key)) else { return nil }
        return UIImage(data: data)
    }

    /// Encodes a thumbnail as HEIC data, preserving `imageOrientation` and handling non-`CGImage` inputs.
    static func encodeThumbnailData(_ image: UIImage) -> Data? {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        let cgImage: CGImage
        let orientation: CGImagePropertyOrientation
        if let backingCGImage = image.cgImage {
            cgImage = backingCGImage
            orientation = cgImagePropertyOrientation(for: image.imageOrientation)
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            let rendered = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
            guard let renderedCGImage = rendered.cgImage else {
                loge("Failed to materialize CGImage for HEIC thumbnail encoding")
                return nil
            }
            cgImage = renderedCGImage
            orientation = .up
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else {
            loge("Failed to create HEIC image destination for thumbnail encoding")
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: heicCompressionQuality,
            kCGImagePropertyOrientation: orientation.rawValue
        ]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length > 0 else {
            loge("Failed to finalize HEIC thumbnail data")
            return nil
        }
        return output as Data
        #else
        return nil
        #endif
    }

    #if canImport(ImageIO)
    private static func cgImagePropertyOrientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        case .left: return .left
        @unknown default: return .up
        }
    }
    #endif
    
    /// Writes an image thumbnail to disk atomically as HEIC.
    ///
    /// - Parameters:
    ///   - image: The `UIImage` to encode.
    ///   - key: The SHA-256 cache key.
    public func saveThumbnail(_ image: UIImage, for key: String) {
        guard let data = Self.encodeThumbnailData(image) else { return }
        let fileURL = thumbnailURL(for: key)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            loge("Failed to write thumbnail to disk: \(error.localizedDescription)")
        }
    }
    
    /// Encodes a thumbnail as HEIC off the caller's executor under a bounded concurrency limit.
    static func encodeThumbnailDataAsync(_ image: UIImage) async -> Data? {
        try? await heicEncodeLimiter.withPermit {
            await Task.detached(priority: .utility) {
                encodeThumbnailData(image)
            }.value
        }
    }

    /// Asynchronously writes pre-encoded HEIC thumbnail data to disk isolated on `MediaDiskCacheActor`.
    func saveThumbnailDataAsync(_ data: Data, for key: String) async {
        let fileURL = thumbnailURL(for: key)
        do {
            try await diskActor.writeData(data, to: fileURL)
        } catch {
            loge("Failed to write thumbnail asynchronously: \(error.localizedDescription)")
        }
    }

    /// Asynchronously saves an image thumbnail to disk as HEIC isolated on `MediaDiskCacheActor`.
    public func saveThumbnailAsync(_ image: UIImage, for key: String) async {
        guard let data = await Self.encodeThumbnailDataAsync(image) else { return }
        await saveThumbnailDataAsync(data, for: key)
    }
    #endif
    
    // MARK: - Video & Document Path Resolution
    
    /// Resolves the on-disk file URL for a cached video file.
    public func localVideoURL(shareName: String, path: String, filename: String, connectionID: String = "") -> URL {
        let key = videoKey(for: shareName, path: path, connectionID: connectionID)
        let ext = (filename as NSString).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "mp4" : ext
        return videosDirectory.appendingPathComponent("\(key).\(safeExt)")
    }
    
    /// Asynchronously migrates legacy unscoped video caches to the scoped canonical path.
    public func migrateLegacyVideoIfNeeded(shareName: String, path: String, filename: String, connectionID: String = "") async {
        guard !connectionID.isEmpty else { return }
        let canonicalURL = localVideoURL(shareName: shareName, path: path, filename: filename, connectionID: connectionID)
        guard !fileManager.fileExists(atPath: canonicalURL.path) else { return }
        let ext = (filename as NSString).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "mp4" : ext
        let legacyKey = videoKey(for: shareName, path: path, connectionID: "")
        let legacyURL = videosDirectory.appendingPathComponent("\(legacyKey).\(safeExt)")
        await diskActor.migrateFile(from: legacyURL, to: canonicalURL)
    }
    
    /// Checks whether a full video file is currently cached and complete on local disk.
    public func hasCachedVideo(shareName: String, path: String, filename: String, connectionID: String = "") -> Bool {
        let url = localVideoURL(shareName: shareName, path: path, filename: filename, connectionID: connectionID)
        return fileManager.fileExists(atPath: url.path)
    }
    
    /// Resolves the on-disk file URL for a cached PDF document.
    public func localDocumentURL(shareName: String, path: String, filename: String, connectionID: String = "") -> URL {
        let key = videoKey(for: shareName, path: path, connectionID: connectionID)
        let ext = (filename as NSString).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "pdf" : ext
        return documentsDirectory.appendingPathComponent("\(key).\(safeExt)")
    }
    
    /// Checks whether a complete copy of a document is cached on disk.
    public func hasCachedDocument(shareName: String, path: String, filename: String, connectionID: String = "") -> Bool {
        let url = localDocumentURL(shareName: shareName, path: path, filename: filename, connectionID: connectionID)
        return fileManager.fileExists(atPath: url.path)
    }
    
    // MARK: - MediaSourceItem Conveniences
    
    /// Resolves the canonical on-disk cached video URL for a `MediaSourceItem`.
    public func localVideoURL(for item: MediaSourceItem) -> URL {
        localVideoURL(
            shareName: item.smbShare ?? "",
            path: item.smbPath ?? item.path,
            filename: item.name,
            connectionID: item.sourceID ?? ""
        )
    }
    
    /// Checks whether a full video file is currently cached for a `MediaSourceItem`.
    public func hasCachedVideo(for item: MediaSourceItem) -> Bool {
        hasCachedVideo(
            shareName: item.smbShare ?? "",
            path: item.smbPath ?? item.path,
            filename: item.name,
            connectionID: item.sourceID ?? ""
        )
    }
    
    /// Resolves the on-disk file URL for a cached document for a `MediaSourceItem`.
    public func localDocumentURL(for item: MediaSourceItem) -> URL {
        localDocumentURL(
            shareName: item.smbShare ?? "",
            path: item.smbPath ?? item.path,
            filename: item.name,
            connectionID: item.sourceID ?? ""
        )
    }
    
    /// Checks whether a complete copy of a document is cached for a `MediaSourceItem`.
    public func hasCachedDocument(for item: MediaSourceItem) -> Bool {
        hasCachedDocument(
            shareName: item.smbShare ?? "",
            path: item.smbPath ?? item.path,
            filename: item.name,
            connectionID: item.sourceID ?? ""
        )
    }
    
    // MARK: - PDF Thumbnail Generation
    
    #if canImport(PDFKit) && canImport(UIKit) && !os(tvOS)
    /// Renders the first page of a PDF document at the given URL into a thumbnail.
    ///
    /// - Parameters:
    ///   - url: File URL of the PDF document.
    ///   - maxDimension: Maximum thumbnail pixel size.
    /// - Returns: A rendered `UIImage` cover image, or `nil` on failure.
    public func generatePDFThumbnail(from url: URL, maxDimension: CGFloat = standardThumbnailDimension) -> UIImage? {
        guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
        let size = CGSize(width: maxDimension, height: maxDimension)
        return page.thumbnail(of: size, for: .mediaBox)
    }
    
    /// Renders the first page of an active parsed `PDFDocument` instance into a thumbnail.
    ///
    /// - Parameters:
    ///   - doc: The parsed `PDFDocument` instance.
    ///   - maxDimension: Maximum thumbnail pixel size.
    /// - Returns: A rendered `UIImage` cover image, or `nil` on failure.
    public func generatePDFThumbnail(from doc: PDFDocument, maxDimension: CGFloat = standardThumbnailDimension) -> UIImage? {
        guard let page = doc.page(at: 0) else { return nil }
        let size = CGSize(width: maxDimension, height: maxDimension)
        return page.thumbnail(of: size, for: .mediaBox)
    }
    
    /// Renders a PDF cover thumbnail from an in-memory byte buffer.
    ///
    /// For payloads exceeding 5 MB, stages to temporary disk storage to utilize virtual memory
    /// mapping (`mmap`) via `PDFDocument(url:)`, avoiding large dirty heap spikes during rasterization.
    /// For payloads $\le 5\text{ MB}$ (including 1 MB fast-path prefix reads), decodes purely in-memory.
    ///
    /// - Parameters:
    ///   - data: The raw PDF byte data.
    ///   - maxDimension: Maximum thumbnail pixel size.
    /// - Returns: A rendered `UIImage` cover image, or `nil` on failure.
    public func generatePDFThumbnail(from data: Data, maxDimension: CGFloat = standardThumbnailDimension) -> UIImage? {
        if data.isEmpty { return nil }
        if data.count > 5 * 1024 * 1024 {
            let tempURL = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
            do {
                try data.write(to: tempURL, options: .atomic)
                defer { try? fileManager.removeItem(at: tempURL) }
                return generatePDFThumbnail(from: tempURL, maxDimension: maxDimension)
            } catch {
                // Fall back to in-memory decoding if temporary write fails
            }
        }
        guard let doc = PDFDocument(data: data), let page = doc.page(at: 0) else { return nil }
        let size = CGSize(width: maxDimension, height: maxDimension)
        return page.thumbnail(of: size, for: .mediaBox)
    }
    #elseif canImport(UIKit)
    public func generatePDFThumbnail(from url: URL, maxDimension: CGFloat = standardThumbnailDimension) -> UIImage? {
        nil
    }
    public func generatePDFThumbnail(from data: Data, maxDimension: CGFloat = standardThumbnailDimension) -> UIImage? {
        nil
    }
    #endif
    
    // MARK: - Video Thumbnail Timing Constants
    
    /// The default timestamp sampled for video thumbnails (15.0s) to avoid black introductory frames.
    public static let defaultVideoThumbnailTime = CMTime(seconds: 15.0, preferredTimescale: 600)
    
    /// The keyframe tolerance applied when sampling video thumbnails (2.5s) to allow instant I-frame decoding.
    public static let defaultVideoThumbnailTolerance = CMTime(seconds: 2.5, preferredTimescale: 600)
    
    /// Fallback timestamp when the video is shorter than the default thumbnail time.
    public static let fallbackVideoThumbnailTime = CMTime(seconds: 0.5, preferredTimescale: 600)
    
    // MARK: - Video Thumbnail Generation
    
    #if canImport(UIKit)
    /// Generates a video thumbnail frame from a local file using `AVAssetImageGenerator`.
    ///
    /// First attempts preferred keyframe time (15s); if that fails or video is shorter, falls back to frame zero.
    ///
    /// - Parameters:
    ///   - localURL: The local video file URL.
    ///   - maxDimension: Maximum pixel bounding box.
    ///   - preferredTime: Target timestamp.
    /// - Returns: A rendered `UIImage`, or `nil` on failure.
    public func generateVideoThumbnail(
        from localURL: URL,
        maxDimension: CGFloat = standardThumbnailDimension,
        preferredTime: CMTime = defaultVideoThumbnailTime
    ) async -> UIImage? {
        if SupportedMediaTypes.isExtendedVideo(extension: localURL.pathExtension) {
            return await generateExtendedVideoThumbnail(from: localURL, maxDimension: maxDimension, preferredTime: preferredTime)
        }
        
        let asset = AVURLAsset(url: localURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        generator.requestedTimeToleranceBefore = Self.defaultVideoThumbnailTolerance
        generator.requestedTimeToleranceAfter = Self.defaultVideoThumbnailTolerance
        
        // 1. Try preferred time (defaults to 15.0s):
        if let (cgImage, _) = try? await generator.image(at: preferredTime) {
            return UIImage(cgImage: cgImage)
        }
        guard !Task.isCancelled else { return nil }
        
        // 2. Fallback to keyframe at zero (e.g. for short videos < 15s):
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        if let (cgImage, _) = try? await generator.image(at: .zero) {
            return UIImage(cgImage: cgImage)
        }
        guard !Task.isCancelled else { return nil }

        // 3. Fallback to VLCKit when AVFoundation cannot decode the container/codec (e.g. certain MP4s):
        return await extractExtendedVideoThumbnailWithVLC(
            from: localURL,
            maxDimension: maxDimension,
            preferredTime: preferredTime
        )
    }
    
    /// Generates a video thumbnail frame for an extended video file (MKV, AVI, WebM, etc.).
    public func generateExtendedVideoThumbnail(
        from localURL: URL,
        maxDimension: CGFloat = standardThumbnailDimension,
        preferredTime: CMTime = defaultVideoThumbnailTime
    ) async -> UIImage? {
        if let thumb = await extractExtendedVideoThumbnailWithVLC(
            from: localURL,
            maxDimension: maxDimension,
            preferredTime: preferredTime
        ) {
            return thumb
        }
        guard !Task.isCancelled else { return nil }
        
        let asset = AVURLAsset(url: localURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        if let (cgImage, _) = try? await generator.image(at: preferredTime) {
            return UIImage(cgImage: cgImage)
        }
        guard !Task.isCancelled else { return nil }
        if let (cgImage, _) = try? await generator.image(at: .zero) {
            return UIImage(cgImage: cgImage)
        }
        return nil
    }

    private func extractExtendedVideoThumbnailWithVLC(
        from localURL: URL,
        maxDimension: CGFloat,
        preferredTime: CMTime
    ) async -> UIImage? {
        let initialPosition: Float = preferredTime <= .zero ? 0.0 : 0.02
        if let thumb = await VLCVideoThumbnailActor.shared.generateThumbnail(
            from: localURL,
            maxDimension: maxDimension,
            snapshotPosition: initialPosition,
            timeoutSeconds: 4.0
        ) {
            return thumb
        }
        guard !Task.isCancelled else { return nil }

        // If a non-zero timestamp was requested and failed, fall back to keyframe zero
        if preferredTime > .zero {
            if let thumb = await VLCVideoThumbnailActor.shared.generateThumbnail(
                from: localURL,
                maxDimension: maxDimension,
                snapshotPosition: 0.0,
                timeoutSeconds: 4.0
            ) {
                return thumb
            }
        }
        return nil
    }
    #endif
}
