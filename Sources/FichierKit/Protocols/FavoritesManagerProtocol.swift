//
//  FavoritesManagerProtocol.swift
//  FichierKit
//

import Foundation

/// Abstraction for tracking and toggling user-favorited media item identifiers.
@MainActor
public protocol FavoritesManagerProtocol: Sendable {
    /// Checks whether the specified item ID is currently marked as a favorite.
    func isFavorite(id: String) -> Bool

    /// Toggles the favorite status for a given identifier and persists the update.
    ///
    /// - Returns: `true` if the item is now favorited, `false` if it was unfavorited.
    @discardableResult
    func toggleFavorite(id: String) -> Bool
}
