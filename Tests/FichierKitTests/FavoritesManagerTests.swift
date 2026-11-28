//
//  FavoritesManagerTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("FavoritesManager Tests")
@MainActor
struct FavoritesManagerTests {
    private func makeCleanManager() throws -> (manager: FavoritesManager, defaults: UserDefaults, suiteName: String) {
        let suiteName = "FavoritesManagerTests_\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (FavoritesManager(userDefaults: defaults), defaults, suiteName)
    }

    @Test("Verify toggleFavorite adds and removes item IDs and persists across instances")
    func testToggleAndPersistence() throws {
        let (manager, defaults, suiteName) = try makeCleanManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let itemID = "video-123"

        #expect(!manager.isFavorite(id: itemID))

        let added = manager.toggleFavorite(id: itemID)
        #expect(added)
        #expect(manager.isFavorite(id: itemID))

        let reloaded = FavoritesManager(userDefaults: defaults)
        #expect(reloaded.isFavorite(id: itemID))

        let removed = reloaded.toggleFavorite(id: itemID)
        #expect(!removed)
        #expect(!reloaded.isFavorite(id: itemID))
    }

    @Test("Verify MediaSourceItem convenience helpers")
    func testMediaSourceItemHelpers() throws {
        let (manager, defaults, suiteName) = try makeCleanManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let item = MediaSourceItem(
            id: "smb://server/share/movie.mp4",
            name: "movie.mp4",
            path: "/movie.mp4",
            type: .video,
            size: 1024
        )

        #expect(!manager.isFavorite(item))
        #expect(manager.toggleFavorite(item))
        #expect(manager.isFavorite(item))
    }
}
