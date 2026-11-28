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
    private func makeCleanManager() -> (manager: FavoritesManager, defaults: UserDefaults) {
        let suiteName = "FavoritesManagerTests_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let manager = FavoritesManager(userDefaults: defaults)
        return (manager, defaults)
    }

    @Test("Verify toggleFavorite adds and removes item IDs and persists across instances")
    func testToggleAndPersistence() {
        let (manager, defaults) = makeCleanManager()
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
    func testMediaSourceItemHelpers() {
        let (manager, _) = makeCleanManager()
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
