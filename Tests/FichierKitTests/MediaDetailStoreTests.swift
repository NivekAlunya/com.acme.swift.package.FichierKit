//
//  MediaDetailStoreTests.swift
//  FichierKitTests
//
//

import Foundation
import Testing
@testable import FichierKit

#if canImport(UIKit)
import UIKit
#endif

@Suite("MediaDetailStore and Formatting Tests")
struct MediaDetailStoreTests {

    @Test("Format video duration accurately")
    func testFormatDuration() {
        #expect(MediaFormatHelper.formatDuration(0) == "")
        #expect(MediaFormatHelper.formatDuration(-10) == "")
        #expect(MediaFormatHelper.formatDuration(.nan) == "")
        #expect(MediaFormatHelper.formatDuration(.infinity) == "")

        // Under 1 minute
        #expect(MediaFormatHelper.formatDuration(12) == "00:12")

        // Multi-minute under 1 hour
        #expect(MediaFormatHelper.formatDuration(165) == "02:45")

        // Exactly 1 hour
        #expect(MediaFormatHelper.formatDuration(3600) == "1:00:00")

        // Over 1 hour
        #expect(MediaFormatHelper.formatDuration(4530) == "1:15:30")

        // Overflow bounds protection
        #expect(MediaFormatHelper.formatDuration(.greatestFiniteMagnitude) == "")
        #expect(MediaFormatHelper.formatDuration(Double(Int.max) * 2) == "")
    }

    @Test("Format timestamp clock strings accurately")
    func testFormatTimestamp() {
        #expect(MediaFormatHelper.formatTimestamp(0) == "00:00")
        #expect(MediaFormatHelper.formatTimestamp(0, zeroPaddedMinutes: false) == "0:00")
        #expect(MediaFormatHelper.formatTimestamp(-5) == "00:00")
        #expect(MediaFormatHelper.formatTimestamp(.nan) == "00:00")

        #expect(MediaFormatHelper.formatTimestamp(12) == "00:12")
        #expect(MediaFormatHelper.formatTimestamp(12, zeroPaddedMinutes: false) == "0:12")

        #expect(MediaFormatHelper.formatTimestamp(83, zeroPaddedMinutes: false) == "1:23")
        #expect(MediaFormatHelper.formatTimestamp(83, zeroPaddedMinutes: true) == "01:23")

        #expect(MediaFormatHelper.formatTimestamp(3665, zeroPaddedHours: true) == "01:01:05")
        #expect(MediaFormatHelper.formatTimestamp(3665, zeroPaddedHours: false, zeroPaddedMinutes: false) == "1:01:05")
    }

    @Test("Format image frame dimensions accurately")
    func testFormatDimensions() {
        #expect(MediaFormatHelper.formatDimensions(width: 0, height: 0) == "")
        #expect(MediaFormatHelper.formatDimensions(width: -100, height: 200) == "")
        #expect(MediaFormatHelper.formatDimensions(width: 1920, height: 1080) == "1920 × 1080")
        #expect(MediaFormatHelper.formatDimensions(width: 3840, height: 2160) == "3840 × 2160")
    }

    @Test("Format PDF page count accurately")
    func testFormatPageCount() {
        #expect(MediaFormatHelper.formatPageCount(0) == "")
        #expect(MediaFormatHelper.formatPageCount(-1) == "")
        #expect(MediaFormatHelper.formatPageCount(1) == "1 page")
        #expect(MediaFormatHelper.formatPageCount(12) == "12 pages")
    }

    @Test("Format byte counts and unit rollover boundaries accurately")
    func testFormatByteCountBoundaries() {
        #expect(MediaFormatHelper.formatByteCount(-10) == "0 B")
        #expect(MediaFormatHelper.formatByteCount(0) == "0 B")
        #expect(MediaFormatHelper.formatByteCount(999) == "999 B")
        #expect(MediaFormatHelper.formatByteCount(1_000) == "1 KB")
        #expect(MediaFormatHelper.formatByteCount(999_499) == "999 KB")
        #expect(MediaFormatHelper.formatByteCount(999_500) == "1.0 MB")
        #expect(MediaFormatHelper.formatByteCount(1_000_000) == "1.0 MB")
        #expect(MediaFormatHelper.formatByteCount(999_949_999) == "999.9 MB")
        #expect(MediaFormatHelper.formatByteCount(999_950_000) == "1.00 GB")
        #expect(MediaFormatHelper.formatByteCount(1_000_000_000) == "1.00 GB")
        #expect(MediaFormatHelper.formatByteCount(999_994_999_999) == "999.99 GB")
        #expect(MediaFormatHelper.formatByteCount(999_995_000_000) == "1.00 TB")
        #expect(MediaFormatHelper.formatByteCount(1_500_000_000_000) == "1.50 TB")
    }

    @Test("MediaDetailStore synchronous caching and registration")
    @MainActor
    func testMediaDetailStoreCache() {
        let store = MediaDetailStore.shared
        store.clearCache()

        let itemID = "test-item-123"
        #expect(store.cachedDetail(for: itemID) == nil)

        store.registerDetail("3840 × 2160", for: itemID)
        #expect(store.cachedDetail(for: itemID) == "3840 × 2160")

        store.clearCache()
        #expect(store.cachedDetail(for: itemID) == nil)
    }

    @Test("Resolve folder returns nil")
    @MainActor
    func testResolveFolder() async {
        let store = MediaDetailStore.shared
        let folderItem = MediaSourceItem(
            id: "folder-1",
            name: "Documents",
            path: "Documents",
            type: .folder
        )

        let detail = await store.resolveDetail(for: folderItem)
        #expect(detail == nil)
    }

    @Test("Resolve PDF returns nil (page count disabled)")
    @MainActor
    func testResolvePDFReturnsNil() async {
        let store = MediaDetailStore.shared
        #if !os(tvOS)
        let itemType: MediaItemType = .document
        #else
        let itemType: MediaItemType = .image
        #endif
        let pdfItem = MediaSourceItem(
            id: "pdf-1",
            name: "Document.pdf",
            path: "Document.pdf",
            type: itemType
        )

        let detail = await store.resolveDetail(for: pdfItem)
        #expect(detail == nil)
    }

    @Test("Parse duration handles valid and invalid inputs safely")
    func testParseDurationEdgeCases() {
        // Valid inputs
        #expect(MediaFormatHelper.parseDuration("00:00") == 0.0)
        #expect(MediaFormatHelper.parseDuration("02:45") == 165.0)
        #expect(MediaFormatHelper.parseDuration("1:15:30") == 4530.0)
        #expect(MediaFormatHelper.parseDuration("  03:10  ") == 190.0)

        // Invalid inputs that must return nil without traps
        #expect(MediaFormatHelper.parseDuration("NaN") == nil)
        #expect(MediaFormatHelper.parseDuration("inf") == nil)
        #expect(MediaFormatHelper.parseDuration("Infinity") == nil)
        #expect(MediaFormatHelper.parseDuration("-05:00") == nil)
        #expect(MediaFormatHelper.parseDuration("02::45") == nil)
        #expect(MediaFormatHelper.parseDuration(":02:45") == nil)
        #expect(MediaFormatHelper.parseDuration("02:45:") == nil)
        #expect(MediaFormatHelper.parseDuration("1:2:3:4") == nil)
        #expect(MediaFormatHelper.parseDuration("") == nil)
        #expect(MediaFormatHelper.parseDuration("invalid") == nil)
    }

    @Test("Parse dimensions handles valid and invalid inputs safely")
    func testParseDimensionsEdgeCases() {
        // Valid inputs with unicode cross and ascii x
        let d1 = MediaFormatHelper.parseDimensions("3840 × 2160")
        #expect(d1?.width == 3840 && d1?.height == 2160)

        let d2 = MediaFormatHelper.parseDimensions("1920 x 1080")
        #expect(d2?.width == 1920 && d2?.height == 1080)

        // Invalid inputs
        #expect(MediaFormatHelper.parseDimensions("0 × 100") == nil)
        #expect(MediaFormatHelper.parseDimensions("100 × 0") == nil)
        #expect(MediaFormatHelper.parseDimensions("-100 × 200") == nil)
        #expect(MediaFormatHelper.parseDimensions("NaN × 100") == nil)
        #expect(MediaFormatHelper.parseDimensions("3840") == nil)
        #expect(MediaFormatHelper.parseDimensions("") == nil)
        #expect(MediaFormatHelper.parseDimensions("invalid") == nil)
    }

    @Test("MediaDetailStore caches parsed numeric resolution and duration")
    @MainActor
    func testMediaDetailStoreNumericCaching() {
        let store = MediaDetailStore.shared
        store.clearCache()

        let imgID = "img-item"
        let vidID = "vid-item"

        store.registerDetail("3840 × 2160", for: imgID)
        #expect(store.resolution(for: imgID) == 3840 * 2160)
        #expect(store.dimensions(for: imgID)?.width == 3840)
        #expect(store.duration(for: imgID) == nil)

        store.registerDetail("02:30", for: vidID)
        #expect(store.duration(for: vidID) == 150.0)
        #expect(store.resolution(for: vidID) == nil)

        store.clearCache()
        #expect(store.resolution(for: imgID) == nil)
        #expect(store.duration(for: vidID) == nil)
    }

    @Test("MediaDetailStore prevents integer overflow and clears stale numeric caches")
    @MainActor
    func testMediaDetailStoreOverflowAndCacheConsistency() {
        let store = MediaDetailStore.shared
        store.clearCache()

        let itemID = "multimedia-item"

        // 1. Initial registration with resolution (image)
        store.registerDetail("1920 × 1080", for: itemID)
        #expect(store.resolution(for: itemID) == 1920 * 1080)
        #expect(store.duration(for: itemID) == nil)

        // 2. Overwrite with duration (e.g. item re-classified as video): resolution cache must be cleared
        store.registerDetail("01:30", for: itemID)
        #expect(store.cachedDetail(for: itemID) == "01:30")
        #expect(store.resolution(for: itemID) == nil)
        #expect(store.duration(for: itemID) == 90.0)

        // 3. Overwrite with document page count: duration cache must also be cleared
        store.registerDetail("12 pages", for: itemID)
        #expect(store.cachedDetail(for: itemID) == "12 pages")
        #expect(store.resolution(for: itemID) == nil)
        #expect(store.duration(for: itemID) == nil)

        // 4. Overflow protection: dimensions that exceed Int bounds must not trap and return nil
        let overflowID = "overflow-item"
        store.registerDetail("\(Int.max) × 2", for: overflowID)
        #expect(store.resolution(for: overflowID) == nil)
    }

    @Test("MediaSortKey CaseIterable and Codable round-trip")
    func testMediaSortKeyCodable() throws {
        #expect(MediaSortKey.allCases.count == 7)
        #expect(MediaSortKey.allCases == [.name, .date, .size, .type, .kind, .resolution, .duration])

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for key in MediaSortKey.allCases {
            let data = try encoder.encode(key)
            let decoded = try decoder.decode(MediaSortKey.self, from: data)
            #expect(decoded == key)
        }
    }

    @Test("Concurrent resolution queries for the same item are deduplicated")
    @MainActor
    func testConcurrentResolutionDeduplication() async {
        let store = MediaDetailStore.shared
        store.clearCache()

        let folderItem = MediaSourceItem(
            id: "dedup-folder-1",
            name: "Folder",
            path: "Folder",
            type: .folder
        )

        // Launch multiple concurrent resolution requests
        async let first = store.resolveDetail(for: folderItem)
        async let second = store.resolveDetail(for: folderItem)
        async let third = store.resolveDetail(for: folderItem)

        let (r1, r2, r3) = await (first, second, third)
        #expect(r1 == nil)
        #expect(r2 == nil)
        #expect(r3 == nil)
    }

    @Test("MediaDetailDiskStore persistenceKey survives external folder moves and reloads snapshot")
    @MainActor
    func testDiskPersistenceSurvivesExternalMove() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let modDate = Date(timeIntervalSince1970: 1_750_000_000)
        let original = MediaSourceItem(
            id: "conn-1|Share::/Inbox/clip.mp4",
            name: "clip.mp4",
            path: "/Inbox/clip.mp4",
            type: .video,
            size: 1_024_000,
            modifiedDate: modDate,
            sourceID: "conn-1",
            smbShare: "Share",
            smbPath: "/Inbox/clip.mp4"
        )
        let moved = MediaSourceItem(
            id: "conn-1|Share::/Archive/clip.mp4",
            name: "clip.mp4",
            path: "/Archive/clip.mp4",
            type: .video,
            size: 1_024_000,
            modifiedDate: modDate,
            sourceID: "conn-1",
            smbShare: "Share",
            smbPath: "/Archive/clip.mp4"
        )

        #expect(MediaDetailDiskStore.persistenceKey(for: original) == MediaDetailDiskStore.persistenceKey(for: moved))

        let writer = MediaDetailDiskStore(fileURL: tempURL)
        await writer.writeNow([MediaDetailDiskStore.persistenceKey(for: original): "12:34"])

        let reloadedStore = MediaDetailStore(diskFileURL: tempURL)
        #expect(reloadedStore.cachedDetail(for: moved) == "12:34")
    }

    #if canImport(UIKit)
    @Test("Items skipped during active playback are not excluded from retry in failedKeys")
    @MainActor
    func testPlaybackActiveDoesNotSuppressRetry() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_playback_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let pngData = try #require(image.pngData())

        let server = SavedSMBConnection(host: "192.168.1.50", username: "kevin", lastConnected: Date())
        let client = MockSMBClient(mockShares: ["Photos"], mockFileData: ["Photos/pic.png": pngData])
        let sharesSource = SharesMediaSource(server: server, client: client)
        let resolver = DefaultMediaSourceResolver()
        await resolver.register(source: sharesSource)

        let item = MediaSourceItem(
            id: "\(server.id)|Photos::pic.png",
            name: "pic.png",
            path: "pic.png",
            type: .image,
            size: Int64(pngData.count),
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_000),
            sourceID: server.id,
            smbShare: "Photos",
            smbPath: "pic.png"
        )

        let store = MediaDetailStore(diskFileURL: tempURL)
        store.setPlaybackActive(true)
        let skipped = await store.resolveDetail(for: item, resolver: resolver)
        #expect(skipped == nil)

        store.setPlaybackActive(false)
        let resolved = await store.resolveDetail(for: item, resolver: resolver)
        #expect(resolved == "24 × 24")
    }
    @Test("cachedDetail promotes disk hits to memory without incrementing revision")
    @MainActor
    func testCachedDetailDiskHitDoesNotBumpRevision() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_rev_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let item = MediaSourceItem(
            id: "conn-1|Share::clip.mp4",
            name: "clip.mp4",
            path: "clip.mp4",
            type: .video,
            size: 500_000,
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_000),
            sourceID: "conn-1",
            smbShare: "Share",
            smbPath: "clip.mp4"
        )
        let writer = MediaDetailDiskStore(fileURL: tempURL)
        await writer.writeNow([MediaDetailDiskStore.persistenceKey(for: item): "04:20"])

        let store = MediaDetailStore(diskFileURL: tempURL)
        let initialRevision = store.revision

        #expect(store.cachedDetail(for: item) == "04:20")
        #expect(store.revision == initialRevision)
        #expect(store.cachedDetail(for: item.id) == "04:20")
    }

    @Test("registerAndPersistDetail persists via debounced save and survives reload")
    @MainActor
    func testRegisterAndPersistDetailSurvivesReload() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_persist_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let item = MediaSourceItem(
            id: "conn-1|Share::movie.mkv",
            name: "movie.mkv",
            path: "movie.mkv",
            type: .video,
            size: 9_999_999,
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_123),
            sourceID: "conn-1",
            smbShare: "Share",
            smbPath: "movie.mkv"
        )

        let store = MediaDetailStore(diskFileURL: tempURL)
        store.registerAndPersistDetail("1:23:45", for: item)
        #expect(store.cachedDetail(for: item.id) == "1:23:45")

        // Wait for the default 800ms store coalesce delay to flush to disk.
        var persisted = false
        for _ in 0..<40 {
            if FileManager.default.fileExists(atPath: tempURL.path) {
                persisted = true
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(persisted)

        let reloaded = MediaDetailStore(diskFileURL: tempURL)
        #expect(reloaded.cachedDetail(for: item) == "1:23:45")
    }

    @Test("Transient SMB failures are not blacklisted in failedKeys")
    @MainActor
    func testTransientSMBFailureRemainsRetryable() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_retry_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 15), format: format).image { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 15))
        }
        let pngData = try #require(image.pngData())

        let server = SavedSMBConnection(host: "192.168.1.51", username: "kevin", lastConnected: Date())
        let client = RecordingMockSMBClient()
        let sharesSource = SharesMediaSource(server: server, client: client)
        let resolver = DefaultMediaSourceResolver()
        await resolver.register(source: sharesSource)

        let item = MediaSourceItem(
            id: "\(server.id)|Photos::transient.png",
            name: "transient.png",
            path: "transient.png",
            type: .image,
            size: Int64(pngData.count),
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_000),
            sourceID: server.id,
            smbShare: "Photos",
            smbPath: "transient.png"
        )

        let store = MediaDetailStore(diskFileURL: tempURL)
        let firstAttempt = await store.resolveDetail(for: item, resolver: resolver)
        #expect(firstAttempt == nil)

        client.setFileData(pngData, for: "Photos/transient.png")
        let secondAttempt = await store.resolveDetail(for: item, resolver: resolver)
        #expect(secondAttempt == "30 × 15")
    }
    @Test("Continuous registerAndPersistDetail bursts flush within persistDelay without starvation")
    @MainActor
    func testContinuousDetailRegistrationsDoNotStarveSave() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_nostarve_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = MediaDetailStore(diskFileURL: tempURL, persistDelay: .milliseconds(60))
        for idx in 1...8 {
            let item = MediaSourceItem(
                id: "conn-1|Share::item\(idx).mp4",
                name: "item\(idx).mp4",
                path: "item\(idx).mp4",
                type: .video,
                size: 1000,
                modifiedDate: Date(timeIntervalSince1970: 1_750_000_000 + Double(idx)),
                sourceID: "conn-1",
                smbShare: "Share",
                smbPath: "item\(idx).mp4"
            )
            store.registerAndPersistDetail("00:0\(idx)", for: item)
            try? await Task.sleep(for: .milliseconds(15))
        }

        #expect(FileManager.default.fileExists(atPath: tempURL.path))
    }

    @Test("MediaDetailStore.flush writes immediately before persistDelay and skips when clean")
    @MainActor
    func testMediaDetailStoreFlushWritesImmediatelyAndNoOpsWhenClean() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_flush_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = MediaDetailStore(diskFileURL: tempURL, persistDelay: .seconds(30))
        await store.flush()
        #expect(!FileManager.default.fileExists(atPath: tempURL.path))

        let item = MediaSourceItem(
            id: "conn-1|Share::flush.mp4",
            name: "flush.mp4",
            path: "flush.mp4",
            type: .video,
            size: 1234,
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_000),
            sourceID: "conn-1",
            smbShare: "Share",
            smbPath: "flush.mp4"
        )
        store.registerAndPersistDetail("05:00", for: item)
        await store.flush()

        let reloaded = MediaDetailStore(diskFileURL: tempURL)
        #expect(reloaded.cachedDetail(for: item) == "05:00")
    }

    @Test("Extended image header fallback uses readMediaRange without re-reading initial 64 KB")
    @MainActor
    func testExtendedImageHeaderUsesRangeRead() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("media_details_range_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 16), format: format).image { ctx in
            UIColor.systemRed.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        }
        let baseJPEG = try #require(image.jpegData(compressionQuality: 0.9))
        #expect(baseJPEG.count > 2)

        // Insert two 40 KB COM segments after SOI (FF D8) so SOF0 sits beyond the 64 KB initial prefix.
        var paddedJPEG = Data(baseJPEG.prefix(2))
        let commentPayload = Data(repeating: 0x20, count: 40_000)
        let segmentLength = UInt16(commentPayload.count + 2).bigEndian
        let lengthBytes = withUnsafeBytes(of: segmentLength) { Data($0) }
        for _ in 0..<2 {
            paddedJPEG.append(contentsOf: [0xFF, 0xFE])
            paddedJPEG.append(lengthBytes)
            paddedJPEG.append(commentPayload)
        }
        paddedJPEG.append(baseJPEG.dropFirst(2))

        let server = SavedSMBConnection(host: "192.168.1.52", username: "kevin", lastConnected: Date())
        let client = RecordingMockSMBClient(fileData: ["Photos/big_exif.jpg": paddedJPEG])
        let sharesSource = SharesMediaSource(server: server, client: client)
        let resolver = DefaultMediaSourceResolver()
        await resolver.register(source: sharesSource)

        let item = MediaSourceItem(
            id: "\(server.id)|Photos::big_exif.jpg",
            name: "big_exif.jpg",
            path: "big_exif.jpg",
            type: .image,
            size: Int64(paddedJPEG.count),
            modifiedDate: Date(timeIntervalSince1970: 1_750_000_000),
            sourceID: server.id,
            smbShare: "Photos",
            smbPath: "big_exif.jpg"
        )

        let store = MediaDetailStore(diskFileURL: tempURL)
        let resolved = await store.resolveDetail(for: item, resolver: resolver)
        #expect(resolved == "32 × 16")
        #expect(client.readFileDataCalls.count == 1)
        #expect(client.readFileDataCalls.first?.maxBytes == 65_536)
        #expect(client.readMediaRangeCalls.count == 1)
        #expect(client.readMediaRangeCalls.first?.offset == 65_536)
        #expect(client.readMediaRangeCalls.first?.length == 196_608)
    }

    #endif
}
