//
//  FichierThemeSkin.swift
//  FichierKit
//

import SwiftUI

/// Selectable visual skin for Fichier across iOS, iPadOS, macOS, and tvOS.
public enum FichierThemeSkin: String, CaseIterable, Identifiable, Sendable {
    /// Default brand palette featuring Periwinkle, Seafoam Mint, and Warm Peach accents.
    case classic

    /// Retro computer palette: Apple II P31 Phosphor Green in dark mode and Macintosh 1984 in light mode.
    case matrix

    public var id: String { rawValue }

    /// The adaptive color palette for this skin.
    public var palette: FichierThemePalette {
        switch self {
        case .classic:
            return .classic
        case .matrix:
            return .matrix
        }
    }

    /// Resolves the palette for a specific application `ColorScheme`, preserving Macintosh 1984 player colors in light mode.
    public func palette(for colorScheme: ColorScheme) -> FichierThemePalette {
        switch (self, colorScheme) {
        case (.classic, _):
            return .classic
        case (.matrix, .light):
            return .macintosh1984
        case (.matrix, .dark):
            return .appleIIMatrix
        @unknown default:
            return .appleIIMatrix
        }
    }
}
