//
//  MediaDiskCacheActorTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("MediaDiskCacheActor Tests")
struct MediaDiskCacheActorTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MediaDiskCacheActorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("writeData and readData round-trip binary payload")
    func writeAndReadRoundTrip() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let actor = MediaDiskCacheActor()
        let targetURL = tempDir.appendingPathComponent("nested/sample.bin")
        let payload = Data([0x01, 0x02, 0x03, 0x04])

        #expect(await actor.readData(from: targetURL) == nil)
        try await actor.writeData(payload, to: targetURL)
        #expect(await actor.readData(from: targetURL) == payload)
    }

    @Test("migrateFile moves source to destination and removes duplicate source if destination exists")
    func migrateFileBehavior() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let actor = MediaDiskCacheActor()
        let legacyURL = tempDir.appendingPathComponent("legacy.jpg")
        let newURL = tempDir.appendingPathComponent("sub/new.jpg")
        let legacyData = Data("legacy".utf8)
        let newData = Data("new".utf8)

        try await actor.writeData(legacyData, to: legacyURL)
        await actor.migrateFile(from: legacyURL, to: newURL)

        #expect(await actor.readData(from: legacyURL) == nil)
        #expect(await actor.readData(from: newURL) == legacyData)

        // When destination already exists, legacy duplicate should be purged without overwriting destination.
        try await actor.writeData(newData, to: newURL)
        try await actor.writeData(legacyData, to: legacyURL)
        await actor.migrateFile(from: legacyURL, to: newURL)

        #expect(await actor.readData(from: legacyURL) == nil)
        #expect(await actor.readData(from: newURL) == newData)
    }

    @Test("removeFiles(in:withExtension:) removes matching regular files case-insensitively and preserves others")
    func removeFilesWithExtensionPreservesHeicAndDirectories() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let actor = MediaDiskCacheActor()
        let lowerJPEG = tempDir.appendingPathComponent("legacy_lower.jpg")
        let upperJPEG = tempDir.appendingPathComponent("nested/legacy_upper.JPG")
        let heicFile = tempDir.appendingPathComponent("current.heic")
        let otherFile = tempDir.appendingPathComponent("keep.png")
        let jpegDir = tempDir.appendingPathComponent("folder.jpg", isDirectory: true)
        let fileInsideJPEGDir = jpegDir.appendingPathComponent("inside.heic")

        try await actor.writeData(Data([0x01]), to: lowerJPEG)
        try await actor.writeData(Data([0x02]), to: upperJPEG)
        try await actor.writeData(Data([0x03]), to: heicFile)
        try await actor.writeData(Data([0x04]), to: otherFile)
        try await actor.writeData(Data([0x05]), to: fileInsideJPEGDir)

        await actor.removeFiles(in: tempDir, withExtension: "jpg")

        #expect(await actor.readData(from: lowerJPEG) == nil)
        #expect(await actor.readData(from: upperJPEG) == nil)
        #expect(await actor.readData(from: heicFile) == Data([0x03]))
        #expect(await actor.readData(from: otherFile) == Data([0x04]))
        #expect(FileManager.default.fileExists(atPath: jpegDir.path))
        #expect(await actor.readData(from: fileInsideJPEGDir) == Data([0x05]))
    }

    @Test("calculateTotalSize(in:) sums only regular non-hidden files across directories")
    func calculateTotalSizeSkipsHiddenFilesAndDirectories() async throws {
        let dirA = try makeTempDir()
        let dirB = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let actor = MediaDiskCacheActor()
        try await actor.writeData(Data(repeating: 0x01, count: 10), to: dirA.appendingPathComponent("a.bin"))
        try await actor.writeData(Data(repeating: 0x02, count: 25), to: dirA.appendingPathComponent("nested/b.bin"))
        try await actor.writeData(Data(repeating: 0x03, count: 100), to: dirA.appendingPathComponent(".hidden"))
        try await actor.writeData(Data(repeating: 0x04, count: 15), to: dirB.appendingPathComponent("c.bin"))

        let total = await actor.calculateTotalSize(in: [dirA, dirB])
        #expect(total == 50)
    }

    @Test("evictFilesIfNeeded removes only unprotected stale .part files even under limitBytes")
    func evictFilesIfNeededCleansStalePartFiles() async throws {
        let tempDir = try makeTempDir()
        let symlinkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MediaDiskCacheActorLink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: tempDir)
        defer {
            try? FileManager.default.removeItem(at: symlinkDir)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let actor = MediaDiskCacheActor()
        let stalePart = tempDir.appendingPathComponent("stale.part")
        let freshPart = tempDir.appendingPathComponent("fresh.part")
        let protectedStalePart = tempDir.appendingPathComponent("active.part")
        let protectedStalePartViaSymlink = symlinkDir.appendingPathComponent("active.part")

        try await actor.writeData(Data(repeating: 0xAA, count: 8), to: stalePart)
        try await actor.writeData(Data(repeating: 0xBB, count: 8), to: freshPart)
        try await actor.writeData(Data(repeating: 0xCC, count: 8), to: protectedStalePart)

        let twoHoursAgo = Date().addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: stalePart.path)
        try FileManager.default.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: protectedStalePart.path)

        await actor.evictFilesIfNeeded(
            in: tempDir,
            limitBytes: 1_000_000,
            keeping: [protectedStalePartViaSymlink]
        )

        #expect(await actor.readData(from: stalePart) == nil)
        #expect(await actor.readData(from: freshPart) == Data(repeating: 0xBB, count: 8))
        #expect(await actor.readData(from: protectedStalePart) == Data(repeating: 0xCC, count: 8))
    }

    @Test("evictFilesIfNeeded and clearDirectories honor symlinked protected URLs")
    func symlinkedProtectedURLsSurviveEvictionAndClear() async throws {
        let tempDir = try makeTempDir()
        let symlinkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MediaDiskCacheActorLink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: tempDir)
        defer {
            try? FileManager.default.removeItem(at: symlinkDir)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let actor = MediaDiskCacheActor()
        let protectedFile = tempDir.appendingPathComponent("keep.mp4")
        let protectedViaSymlink = symlinkDir.appendingPathComponent("keep.mp4")
        let evictableFile = tempDir.appendingPathComponent("drop.mp4")
        let otherFile = tempDir.appendingPathComponent("drop2.mp4")

        try await actor.writeData(Data(repeating: 0x11, count: 16), to: protectedFile)
        try await actor.writeData(Data(repeating: 0x22, count: 16), to: evictableFile)
        try await actor.writeData(Data(repeating: 0x33, count: 16), to: otherFile)

        let older = Date().addingTimeInterval(-100)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: protectedFile.path)
        try FileManager.default.setAttributes([.modificationDate: older.addingTimeInterval(10)], ofItemAtPath: evictableFile.path)

        await actor.evictFilesIfNeeded(in: tempDir, limitBytes: 32, keeping: [protectedViaSymlink])

        #expect(await actor.readData(from: protectedFile) == Data(repeating: 0x11, count: 16))
        #expect(await actor.readData(from: evictableFile) == nil)
        #expect(await actor.readData(from: otherFile) == Data(repeating: 0x33, count: 16))

        await actor.clearDirectories([tempDir], protectedURLs: [protectedViaSymlink])

        #expect(await actor.readData(from: protectedFile) == Data(repeating: 0x11, count: 16))
        #expect(await actor.readData(from: otherFile) == nil)
    }
}
