//
//  FichierTheme.swift
//  FichierKit
//

import SwiftUI

/// Default static brand color and surface tokens derived from the Fichier app icon (`fichier.svg` and `Back-1x.png`).
///
/// For live skin switching, prefer reading `@Environment(\.fichierTheme)` injected from `FichierThemeStore`.
public enum FichierTheme {
    // MARK: - Semantic Brand Colors

    /// Primary brand accent (Periwinkle `#A99BFF` in dark mode, `#6E5CE6` in light mode).
    public static let accent: Color = FichierThemePalette.classic.accent

    /// High-contrast dark ink foreground for use on `#A99BFF` focused pills and badges.
    public static let onAccentDark: Color = FichierThemePalette.classic.onAccentDark

    /// Neutral carbon slate (`#1F232A`) for folder badges and dark pill surfaces.
    public static let carbon: Color = FichierThemePalette.classic.carbon

    /// Secondary brand accent (Seafoam Mint `#8FE3C8` in dark mode, `#2BA882` in light mode).
    public static let secondaryAccent: Color = FichierThemePalette.classic.secondaryAccent

    /// Tertiary brand accent (Warm Peach `#FFBFA0` in dark mode, `#D97248` in light mode).
    public static let tertiaryAccent: Color = FichierThemePalette.classic.tertiaryAccent

    // MARK: - Atmospheric Surface Gradient

    /// Top-left deep slate-teal stop (`#253440`) sampled from the tvOS icon background.
    public static let surfaceTop: Color = FichierThemePalette.classic.surfaceTop

    /// Mid-canvas muted dusk-slate stop (`#42526C`).
    public static let surfaceMid: Color = FichierThemePalette.classic.surfaceMid

    /// Bottom-right deep midnight-indigo stop (`#272941`).
    public static let surfaceBottom: Color = FichierThemePalette.classic.surfaceBottom

    /// Atmospheric gradient for dark-mode and tvOS canvases.
    public static var atmosphericBackground: LinearGradient {
        FichierThemePalette.classic.atmosphericBackground
    }
}
