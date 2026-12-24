//
//  SlideshowSettingsStoreProtocol.swift
//  FichierKit
//

import Foundation

/// Abstraction for persisting user slideshow preferences (interval duration and transition style).
public protocol SlideshowSettingsStoreProtocol: Sendable {
    /// Retrieves the persisted slideshow interval duration in seconds (default: 4.0s).
    func loadInterval() -> TimeInterval

    /// Persists a new slideshow interval duration in seconds.
    func saveInterval(_ interval: TimeInterval)

    /// Retrieves the persisted transition animation style (default: `.slide`).
    func loadTransitionStyle() -> SlideshowTransitionStyle

    /// Persists a new transition animation style.
    func saveTransitionStyle(_ style: SlideshowTransitionStyle)
}
