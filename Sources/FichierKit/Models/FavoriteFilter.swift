//
//  FavoriteFilter.swift
//  FichierKit
//

import Foundation

/// Filter category restricting visible media items by favorite status.
public enum FavoriteFilter: String, CaseIterable, Identifiable, Sendable {
    /// Displays all items regardless of favorite status.
    case all = "All"

    /// Displays only items marked as favorites.
    case favorites = "Favorites"

    /// Displays only items not marked as favorites.
    case notFavorites = "NotFavorites"

    /// Stable string identifier for `Identifiable` conformance.
    public var id: String { rawValue }

    /// SF Symbol icon name representing the favorite filter in menus and pickers.
    public var iconName: String {
        switch self {
        case .all:
            return "line.3.horizontal.decrease.circle"
        case .favorites:
            return "heart.fill"
        case .notFavorites:
            return "heart.slash"
        }
    }
}
