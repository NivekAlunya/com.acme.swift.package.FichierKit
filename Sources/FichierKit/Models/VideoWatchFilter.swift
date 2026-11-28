//
//  VideoWatchFilter.swift
//  FichierKit
//

import Foundation

/// Filter category restricting visible videos by playback watch state.
public enum VideoWatchFilter: String, CaseIterable, Identifiable, Sendable {
    /// Displays all items regardless of watch status.
    case all = "All"

    /// Displays only videos marked as completely watched.
    case watched = "Watched"

    /// Displays only videos that have not been completely watched.
    case unwatched = "Unwatched"

    /// Stable string identifier for `Identifiable` conformance.
    public var id: String { rawValue }

    /// SF Symbol icon name representing the watch filter in menus and pickers.
    public var iconName: String {
        switch self {
        case .all:
            return "line.3.horizontal.decrease.circle"
        case .watched:
            return "checkmark.circle.fill"
        case .unwatched:
            return "circle.dashed"
        }
    }
}
