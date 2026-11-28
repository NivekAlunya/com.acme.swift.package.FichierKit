//
//  FavoritesManager+MediaSourceItem.swift
//  FichierKit
//

import Foundation

extension FavoritesManager {
    /// Checks whether the specified media source item is currently marked as a favorite.
    ///
    /// - Parameter item: The `MediaSourceItem` to test.
    /// - Returns: `true` if favorited; `false` otherwise.
    public func isFavorite(_ item: MediaSourceItem) -> Bool {
        isFavorite(id: item.id)
    }

    /// Toggles the favorite status for a given media source item and immediately persists the update.
    ///
    /// - Parameter item: The target `MediaSourceItem`.
    /// - Returns: `true` if the item is now favorited, `false` if it was unfavorited.
    @discardableResult
    public func toggleFavorite(_ item: MediaSourceItem) -> Bool {
        toggleFavorite(id: item.id)
    }
}
