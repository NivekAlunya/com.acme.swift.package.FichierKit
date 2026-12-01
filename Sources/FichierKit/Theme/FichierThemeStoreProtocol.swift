//
//  FichierThemeStoreProtocol.swift
//  FichierKit
//

import Foundation

/// Main-actor interface for reading and persisting the active theme skin and appearance mode.
@MainActor
public protocol FichierThemeStoreProtocol: AnyObject, Sendable {
    /// Active visual skin.
    var skin: FichierThemeSkin { get set }

    /// Active color scheme override (`system`, `light`, or `dark`).
    var appearanceMode: FichierAppearanceMode { get set }

    /// Resolved color palette for `skin`.
    var palette: FichierThemePalette { get }
}
