//
//  VideoPlaybackStoreTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("VideoPlaybackStore Tests")
@MainActor
struct VideoPlaybackStoreTests {
    private struct TestContext {
        let store: VideoPlaybackStore
        let defaults: UserDefaults
        let suiteName: String
    }

    private func makeCleanStore() throws -> TestContext {
        let suiteName = "VideoPlaybackStoreTests_\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let store = VideoPlaybackStore(userDefaults: defaults)
        return TestContext(store: store, defaults: defaults, suiteName: suiteName)
    }

    @Test("Verify VideoPlaybackRecord properties and progress calculation")
    func testRecordProgress() {
        let record = VideoPlaybackRecord(position: 50.0, duration: 100.0)
        #expect(record.progress == 0.5)
        #expect(!record.isFinished)

        let zeroDurationRecord = VideoPlaybackRecord(position: 10.0, duration: 0)
        #expect(zeroDurationRecord.progress == 0.0)

        let clampedRecord = VideoPlaybackRecord(position: 120.0, duration: 100.0)
        #expect(clampedRecord.progress == 1.0)

        let nanRecord = VideoPlaybackRecord(position: Double.nan, duration: 100.0)
        #expect(nanRecord.progress == 0.0)

        let infRecord = VideoPlaybackRecord(position: 10.0, duration: Double.infinity)
        #expect(infRecord.progress == 0.0)
    }

    @Test("Verify savePosition ignores invalid inputs under 2 seconds")
    @MainActor
    func testSavePositionIgnoresShortPlayback() throws {
        let ctx = try makeCleanStore()

        ctx.store.savePosition(1.5, duration: 100.0, for: "item-1")
        #expect(ctx.store.status(for: "item-1") == .unwatched)
        #expect(ctx.store.position(for: "item-1") == nil)

        ctx.store.savePosition(Double.nan, duration: 100.0, for: "item-1")
        #expect(ctx.store.status(for: "item-1") == .unwatched)

        ctx.store.savePosition(10.0, duration: Double.infinity, for: "item-1")
        #expect(ctx.store.status(for: "item-1") == .unwatched)
    }

    @Test("Verify in-progress tracking and resume position")
    @MainActor
    func testInProgressTracking() throws {
        let ctx = try makeCleanStore()

        ctx.store.savePosition(30.0, duration: 120.0, for: "item-2")
        #expect(ctx.store.status(for: "item-2") == .inProgress(progress: 0.25))
        #expect(ctx.store.position(for: "item-2") == 30.0)

        ctx.store.savePosition(60.0, duration: 120.0, for: "item-2")
        #expect(ctx.store.position(for: "item-2") == 60.0)
    }

    @Test("Verify automatic completion detection near end of video")
    @MainActor
    func testAutomaticCompletion() throws {
        let ctx = try makeCleanStore()

        // At 90% watched
        ctx.store.savePosition(92.0, duration: 100.0, for: "item-3")
        #expect(ctx.store.status(for: "item-3") == .finished)
        #expect(ctx.store.position(for: "item-3") == nil)

        // Within final 4s for videos > 15s
        ctx.store.savePosition(57.0, duration: 60.0, for: "item-4")
        #expect(ctx.store.status(for: "item-4") == .finished)
        #expect(ctx.store.position(for: "item-4") == nil)
    }

    @Test("Verify clearPosition removes in-memory and persisted records")
    @MainActor
    func testClearPosition() throws {
        let ctx = try makeCleanStore()

        ctx.store.savePosition(40.0, duration: 100.0, for: "item-5")
        #expect(ctx.store.status(for: "item-5") == .inProgress(progress: 0.4))

        ctx.store.clearPosition(for: "item-5")
        #expect(ctx.store.status(for: "item-5") == .unwatched)
        #expect(ctx.store.position(for: "item-5") == nil)
    }

    @Test("Verify VideoPlaybackStoreProtocol async conformance")
    @MainActor
    func testProtocolConformance() async throws {
        let ctx = try makeCleanStore()
        let protocolStore: any VideoPlaybackStoreProtocol = ctx.store

        await protocolStore.savePlaybackPosition(itemID: "proto-1", time: 45.0, duration: 100.0)
        let pos = await protocolStore.playbackPosition(for: "proto-1")
        #expect(pos == 45.0)

        await protocolStore.clearPlaybackPosition(for: "proto-1")
        let clearedPos = await protocolStore.playbackPosition(for: "proto-1")
        #expect(clearedPos == nil)
    }

    @Test("Verify MediaSourceItem helper methods")
    @MainActor
    func testMediaSourceItemHelpers() throws {
        let ctx = try makeCleanStore()
        let sourceItem = MediaSourceItem(
            id: "smb-item-1",
            name: "movie.mp4",
            path: "Videos/movie.mp4",
            type: .video,
            size: 1024,
            smbShare: "Videos",
            smbPath: "movie.mp4"
        )

        ctx.store.savePosition(25.0, duration: 100.0, for: sourceItem)
        #expect(ctx.store.status(for: sourceItem) == .inProgress(progress: 0.25))
        #expect(ctx.store.position(for: sourceItem) == 25.0)

        ctx.store.markFinished(for: sourceItem)
        #expect(ctx.store.status(for: sourceItem) == .finished)
        #expect(ctx.store.position(for: sourceItem) == nil)

        ctx.store.clearPosition(for: sourceItem)
        #expect(ctx.store.status(for: sourceItem) == .unwatched)
    }

    @Test("Verify persistence and reload across store instances")
    @MainActor
    func testPersistenceAcrossInstances() throws {
        let ctx = try makeCleanStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        ctx.store.savePosition(50.0, duration: 200.0, for: "persist-1")
        ctx.store.flush()

        // Create a new store instance using the same defaults
        let store2 = VideoPlaybackStore(userDefaults: ctx.defaults)
        #expect(store2.status(for: "persist-1") == .inProgress(progress: 0.25))
        #expect(store2.position(for: "persist-1") == 50.0)
    }

    @Test("Verify manual markFinished with zero duration persists across instances")
    @MainActor
    func testManualMarkFinishedWithoutDuration() async throws {
        let ctx = try makeCleanStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        let protocolStore: any VideoPlaybackStoreProtocol = ctx.store
        await protocolStore.markPlaybackFinished(for: "manual-1", duration: 0)
        #expect(ctx.store.status(for: "manual-1") == .finished)

        let reloaded = VideoPlaybackStore(userDefaults: ctx.defaults)
        #expect(reloaded.status(for: "manual-1") == .finished)
        #expect(reloaded.position(for: "manual-1") == nil)
    }

    @Test("Verify manual markFinished with zero duration preserves previously recorded duration")
    @MainActor
    func testManualMarkFinishedPreservesExistingDuration() async throws {
        let ctx = try makeCleanStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        ctx.store.savePosition(30.0, duration: 120.0, for: "preserve-dur")
        await ctx.store.markPlaybackFinished(for: "preserve-dur", duration: 0)

        let reloaded = VideoPlaybackStore(userDefaults: ctx.defaults)
        #expect(reloaded.status(for: "preserve-dur") == .finished)
        #expect(reloaded.records["preserve-dur"]?.duration == 120.0)
    }

    @Test("Preferred playback engine persists across instances and migrates on rename")
    @MainActor
    func testPreferredEnginePersistenceAndMigration() throws {
        let ctx = try makeCleanStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        #expect(ctx.store.preferredEngine(for: "video-mp4") == nil)
        ctx.store.setPreferredEngine(.extended, for: "video-mp4")
        #expect(ctx.store.preferredEngine(for: "video-mp4") == .extended)

        let reloaded = VideoPlaybackStore(userDefaults: ctx.defaults)
        #expect(reloaded.preferredEngine(for: "video-mp4") == .extended)

        reloaded.migratePosition(from: "video-mp4", to: "video-mp4-renamed")
        #expect(reloaded.preferredEngine(for: "video-mp4") == nil)
        #expect(reloaded.preferredEngine(for: "video-mp4-renamed") == .extended)
    }

    @Test("Preferred playback engine handles fallbackKey lookup, cleanup, clearing, and equal-key guard")
    @MainActor
    func testPreferredEngineFallbackKeyEdgeCases() throws {
        let ctx = try makeCleanStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        // Equal id and fallbackKey must not erase the newly stored value
        ctx.store.setPreferredEngine(.extended, for: "same-id", fallbackKey: "same-id")
        #expect(ctx.store.preferredEngine(for: "same-id", fallbackKey: "same-id") == .extended)

        // Legacy fallbackKey lookup works, and writing primary id removes stale fallbackKey
        ctx.store.setPreferredEngine(.extended, for: "legacy-key")
        #expect(ctx.store.preferredEngine(for: "primary-id", fallbackKey: "legacy-key") == .extended)

        ctx.store.setPreferredEngine(.native, for: "primary-id", fallbackKey: "legacy-key")
        #expect(ctx.store.preferredEngine(for: "primary-id") == .native)
        #expect(ctx.store.preferredEngine(for: "legacy-key") == nil)

        // Passing nil clears persisted preference
        ctx.store.setPreferredEngine(nil, for: "primary-id")
        let reloaded = VideoPlaybackStore(userDefaults: ctx.defaults)
        #expect(reloaded.preferredEngine(for: "primary-id") == nil)
    }

    @Test("Continuous savePosition ticks flush within persistDelay without starvation")
    @MainActor
    func testContinuousTicksDoNotStarvePersistence() async throws {
        let suiteName = "VideoPlaybackStoreTests_\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VideoPlaybackStore(userDefaults: defaults, persistDelay: .milliseconds(60))
        // Tick every 15ms for ~120ms (> persistDelay): a resetting debounce would never write.
        for tick in 1...8 {
            store.savePosition(Double(tick * 5), duration: 300.0, for: "stream-item")
            try? await Task.sleep(for: .milliseconds(15))
        }

        let reloaded = VideoPlaybackStore(userDefaults: defaults)
        let persistedPos = reloaded.position(for: "stream-item")
        #expect(persistedPos != nil)
        #expect((persistedPos ?? 0) >= 5.0)
    }

    @Test("Initialization skips rewriting UserDefaults when decoded records are already sanitized")
    @MainActor
    func testInitSkipsPersistWhenRecordsUnchanged() throws {
        let suiteName = "VideoPlaybackStoreTests_\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let cleanRecord = VideoPlaybackRecord(position: 25.0, duration: 120.0, isFinished: false)
        let originalData = try encoder.encode(["clean-item": cleanRecord])
        defaults.set(originalData, forKey: "SMBVideoPlaybackRecords_v2")

        let store = VideoPlaybackStore(userDefaults: defaults)
        #expect(store.position(for: "clean-item") == 25.0)
        #expect(defaults.data(forKey: "SMBVideoPlaybackRecords_v2") == originalData)
    }
}
