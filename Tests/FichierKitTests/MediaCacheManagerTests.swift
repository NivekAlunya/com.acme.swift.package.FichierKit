//
//  MediaCacheManagerTests.swift
//  FichierKitTests
//

import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import FichierKit

@Suite("MediaCacheManager Tests")
struct MediaCacheManagerTests {
    @Test("cacheKey and videoKey are deterministic and scoped by connectionID")
    func keyGenerationIsDeterministicAndScoped() {
        let manager = MediaCacheManager()
        let keyA = manager.cacheKey(for: "Photos", path: "/2026/img.jpg", dimension: 420, connectionID: "conn-1")
        let keyB = manager.cacheKey(for: "Photos", path: "/2026/img.jpg", dimension: 420, connectionID: "conn-1")
        let keyOtherConn = manager.cacheKey(for: "Photos", path: "/2026/img.jpg", dimension: 420, connectionID: "conn-2")

        #expect(keyA == keyB)
        #expect(keyA != keyOtherConn)

        let videoA = manager.videoKey(for: "Movies", path: "/clip.mp4", connectionID: "conn-1")
        let videoB = manager.videoKey(for: "Movies", path: "/clip.mp4", connectionID: "conn-2")
        #expect(videoA != videoB)
    }

    @Test("Metadata fingerprint thumbnailKey stays identical across folder moves")
    func fingerprintKeysSurviveExternalMove() {
        let manager = MediaCacheManager()
        let modDate = Date(timeIntervalSince1970: 1_750_000_000)

        let beforeMove = manager.thumbnailKey(
            for: "Photos",
            path: "/Inbox/pic.jpg",
            name: "pic.jpg",
            size: 4096,
            modifiedDate: modDate,
            isVideo: false,
            connectionID: "conn-1"
        )
        let afterMove = manager.thumbnailKey(
            for: "Photos",
            path: "/Archive/2026/pic.jpg",
            name: "pic.jpg",
            size: 4096,
            modifiedDate: modDate,
            isVideo: false,
            connectionID: "conn-1"
        )

        #expect(beforeMove == afterMove)

        let modified = manager.thumbnailKey(
            for: "Photos",
            path: "/Archive/2026/pic.jpg",
            name: "pic.jpg",
            size: 8192,
            modifiedDate: modDate,
            isVideo: false,
            connectionID: "conn-1"
        )
        #expect(modified != afterMove)

        let datelessA = manager.thumbnailKey(
            for: "Photos",
            path: "/Inbox/pic.jpg",
            name: "pic.jpg",
            size: 4096,
            modifiedDate: nil,
            isVideo: false,
            connectionID: "conn-1"
        )
        let datelessB = manager.thumbnailKey(
            for: "Photos",
            path: "/Archive/2026/pic.jpg",
            name: "pic.jpg",
            size: 4096,
            modifiedDate: nil,
            isVideo: false,
            connectionID: "conn-1"
        )
        #expect(datelessA != datelessB)

        let url = manager.thumbnailFileURL(
            for: "Photos",
            path: "/Archive/2026/pic.jpg",
            name: "pic.jpg",
            size: 4096,
            modifiedDate: modDate,
            isVideo: false,
            connectionID: "conn-1"
        )
        #expect(url.pathExtension == MediaCacheManager.thumbnailFileExtension)
    }

    #if canImport(UIKit)
    @Test("saveThumbnailAsync and getThumbnailAsync persist and retrieve thumbnail image")
    func saveAndLoadThumbnailAsync() async {
        let manager = MediaCacheManager()
        let key = "test-thumb-\(UUID().uuidString)"
        let targetURL = manager.thumbnailsDirectory.appendingPathComponent("\(key).\(MediaCacheManager.thumbnailFileExtension)")
        defer { try? FileManager.default.removeItem(at: targetURL) }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }

        await manager.saveThumbnailAsync(image, for: key)
        #expect(manager.hasThumbnail(for: key))

        let loaded = await manager.getThumbnailAsync(for: key)
        #expect(loaded != nil)
    }

    @Test("generateVideoThumbnail returns nil immediately when task is cancelled")
    func generateVideoThumbnailRespectsCancellation() async {
        let manager = MediaCacheManager()
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cancelled_thumb_\(UUID().uuidString).mp4")

        let task = Task {
            await manager.generateVideoThumbnail(from: missingURL)
        }
        task.cancel()
        let result = await task.value
        #expect(result == nil)
    }

    @Test("SMBImageLoader hasCachedThumbnail finds fingerprinted disk thumbnails")
    func testSMBImageLoaderHasCachedThumbnailUsesFingerprint() async {
        let share = "Photos_\(UUID().uuidString)"
        let connID = "conn-\(UUID().uuidString)"
        let path = "/Inbox/sample.jpg"
        let modDate = Date(timeIntervalSince1970: 1_750_000_000)
        let fileSize: Int64 = 12_345

        let diskKey = MediaCacheManager.shared.thumbnailKey(
            for: share,
            path: "Inbox/sample.jpg",
            name: "sample.jpg",
            size: fileSize,
            modifiedDate: modDate,
            isVideo: false,
            connectionID: connID
        )
        let targetURL = MediaCacheManager.shared.thumbnailsDirectory.appendingPathComponent("\(diskKey).\(MediaCacheManager.thumbnailFileExtension)")
        defer { try? FileManager.default.removeItem(at: targetURL) }

        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        await MediaCacheManager.shared.saveThumbnailAsync(image, for: diskKey)

        let loader = SMBImageLoader()
        let found = await loader.hasCachedThumbnail(
            sourceID: connID,
            share: share,
            path: path,
            fileName: "sample.jpg",
            fileSize: fileSize,
            modifiedDate: modDate,
            targetSize: CGSize(width: 180, height: 180)
        )
        #expect(found)
    }

    @Test("thumbnailKey and thumbnailFileURL respect custom dimension")
    func thumbnailKeyAndURLsRespectDimension() {
        let manager = MediaCacheManager()
        let modDate = Date(timeIntervalSince1970: 1_750_000_000)

        let standardDim = MediaCacheManager.standardThumbnailDimension
        let pathKeyStandard = manager.thumbnailKey(for: "Photos", path: "/pic.jpg", dimension: standardDim)
        let pathKey800 = manager.thumbnailKey(for: "Photos", path: "/pic.jpg", dimension: 800)
        #expect(pathKeyStandard != pathKey800)

        let fpKeyStandard = manager.thumbnailKey(
            for: "Photos",
            path: "/pic.jpg",
            name: "pic.jpg",
            size: 1024,
            modifiedDate: modDate,
            dimension: standardDim
        )
        let fpKey800 = manager.thumbnailKey(
            for: "Photos",
            path: "/pic.jpg",
            name: "pic.jpg",
            size: 1024,
            modifiedDate: modDate,
            dimension: 800
        )
        #expect(fpKeyStandard != fpKey800)

        let urlStandard = manager.thumbnailFileURL(for: "Photos", path: "/pic.jpg", dimension: standardDim)
        let url800 = manager.thumbnailFileURL(for: "Photos", path: "/pic.jpg", dimension: 800)
        #expect(urlStandard != url800)
    }
    #endif
}
