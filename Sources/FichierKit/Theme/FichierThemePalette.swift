//
//  FichierThemePalette.swift
//  FichierKit
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Concrete semantic color and surface tokens for a `FichierThemeSkin`.
///
/// Adapts automatically between light and dark traits on UIKit and AppKit platforms,
/// and provides dedicated `player*` tokens for dark-canvas media player HUDs.
public struct FichierThemePalette: Sendable, Equatable {
    // MARK: - Identity

    /// Unique variant identifier so SwiftUI detects light/dark palette transitions accurately.
    public let id: String

    /// Skin identifier associated with this palette.
    public let skin: FichierThemeSkin

    /// Whether the atmospheric background should also be rendered in light mode.
    public let usesLightAtmosphericBackground: Bool

    // MARK: - Semantic Brand Colors

    /// Primary brand accent for folders, primary actions, and focused tvOS controls.
    public let accent: Color

    /// High-contrast foreground ink for use on bright accent pills and badges.
    public let onAccentDark: Color

    /// Neutral dark surface color for folder badges and pill containers.
    public let carbon: Color

    /// Secondary brand accent for selection rings, connected states, and native playback scrubbers.
    public let secondaryAccent: Color

    /// Tertiary brand accent for VLC engine badges, slideshow indicators, and active search pills.
    public let tertiaryAccent: Color

    // MARK: - Media Player HUD Colors (Dark Video/Photo Canvas)

    /// Primary accent for dark-canvas media player overlays.
    public let playerAccent: Color

    /// Secondary accent for dark-canvas media player overlays (native engine, confirmations).
    public let playerSecondaryAccent: Color

    /// Tertiary accent for dark-canvas media player overlays (VLC engine, active slideshow).
    public let playerTertiaryAccent: Color

    // MARK: - Atmospheric Surface Gradient

    /// Top-leading gradient stop for atmospheric backgrounds.
    public let surfaceTop: Color

    /// Mid-canvas gradient stop for atmospheric backgrounds.
    public let surfaceMid: Color

    /// Bottom-trailing gradient stop for atmospheric backgrounds.
    public let surfaceBottom: Color

    /// Atmospheric gradient for dark-mode, tvOS, and retro light-mode canvases.
    public var atmosphericBackground: LinearGradient {
        LinearGradient(
            colors: [surfaceTop, surfaceMid, surfaceBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Whether the atmospheric gradient replaces the system background for `colorScheme`.
    public func showsAtmosphericBackground(in colorScheme: ColorScheme) -> Bool {
        colorScheme == .dark || usesLightAtmosphericBackground
    }

    // MARK: - Equatable

    public static func == (lhs: FichierThemePalette, rhs: FichierThemePalette) -> Bool {
        lhs.id == rhs.id
    }

    // MARK: - Built-in Presets

    /// Default Fichier palette (Periwinkle, Seafoam Mint, Warm Peach).
    public static let classic = FichierThemePalette(
        id: "classic",
        skin: .classic,
        usesLightAtmosphericBackground: false,
        accent: adaptiveColor(
            light: (red: 0.431, green: 0.361, blue: 0.902),
            dark: (red: 0.663, green: 0.608, blue: 1.000)
        ),
        onAccentDark: adaptiveColor(
            light: (red: 1.000, green: 1.000, blue: 1.000),
            dark: (red: 0.094, green: 0.078, blue: 0.180)
        ),
        carbon: Color(red: 0.122, green: 0.137, blue: 0.165),
        secondaryAccent: adaptiveColor(
            light: (red: 0.169, green: 0.659, blue: 0.510),
            dark: (red: 0.561, green: 0.890, blue: 0.784)
        ),
        tertiaryAccent: adaptiveColor(
            light: (red: 0.851, green: 0.447, blue: 0.282),
            dark: (red: 1.000, green: 0.749, blue: 0.627)
        ),
        playerAccent: Color(red: 0.663, green: 0.608, blue: 1.000),
        playerSecondaryAccent: Color(red: 0.561, green: 0.890, blue: 0.784),
        playerTertiaryAccent: Color(red: 1.000, green: 0.749, blue: 0.627),
        surfaceTop: Color(red: 0.145, green: 0.204, blue: 0.251),
        surfaceMid: Color(red: 0.259, green: 0.322, blue: 0.424),
        surfaceBottom: Color(red: 0.153, green: 0.161, blue: 0.255)
    )

    /// Classic light-mode palette, including high-contrast retro colors for dark player HUDs.
    public static let macintosh1984 = FichierThemePalette(
        id: "macintosh1984",
        skin: .matrix,
        usesLightAtmosphericBackground: true,
        accent: Color(red: 0.078, green: 0.078, blue: 0.078),
        onAccentDark: Color(red: 0.965, green: 0.961, blue: 0.933),
        carbon: Color(red: 0.110, green: 0.110, blue: 0.102),
        secondaryAccent: Color(red: 0.169, green: 0.357, blue: 0.518),
        tertiaryAccent: Color(red: 0.722, green: 0.227, blue: 0.176),
        playerAccent: Color(red: 0.965, green: 0.961, blue: 0.933),
        playerSecondaryAccent: Color(red: 0.447, green: 0.706, blue: 0.910),
        playerTertiaryAccent: Color(red: 0.941, green: 0.416, blue: 0.353),
        surfaceTop: Color(red: 0.949, green: 0.945, blue: 0.918),
        surfaceMid: Color(red: 0.902, green: 0.898, blue: 0.863),
        surfaceBottom: Color(red: 0.965, green: 0.961, blue: 0.933)
    )

    /// Apple II P31 Phosphor Green dark-mode palette.
    public static let appleIIMatrix = FichierThemePalette(
        id: "appleIIMatrix",
        skin: .matrix,
        usesLightAtmosphericBackground: true,
        accent: Color(red: 0.200, green: 1.000, blue: 0.400),
        onAccentDark: Color(red: 0.016, green: 0.078, blue: 0.031),
        carbon: Color(red: 0.043, green: 0.102, blue: 0.059),
        secondaryAccent: Color(red: 0.000, green: 0.898, blue: 0.639),
        tertiaryAccent: Color(red: 0.706, green: 1.000, blue: 0.224),
        playerAccent: Color(red: 0.200, green: 1.000, blue: 0.400),
        playerSecondaryAccent: Color(red: 0.000, green: 0.898, blue: 0.639),
        playerTertiaryAccent: Color(red: 0.706, green: 1.000, blue: 0.224),
        surfaceTop: Color(red: 0.012, green: 0.039, blue: 0.020),
        surfaceMid: Color(red: 0.035, green: 0.118, blue: 0.063),
        surfaceBottom: Color(red: 0.008, green: 0.024, blue: 0.012)
    )

    /// Adaptive Apple II (dark) / Classic Light fallback palette.
    public static let matrix = FichierThemePalette(
        id: "matrix",
        skin: .matrix,
        usesLightAtmosphericBackground: true,
        accent: adaptiveColor(
            light: (red: 0.078, green: 0.078, blue: 0.078),
            dark: (red: 0.200, green: 1.000, blue: 0.400)
        ),
        onAccentDark: adaptiveColor(
            light: (red: 0.965, green: 0.961, blue: 0.933),
            dark: (red: 0.016, green: 0.078, blue: 0.031)
        ),
        carbon: adaptiveColor(
            light: (red: 0.110, green: 0.110, blue: 0.102),
            dark: (red: 0.043, green: 0.102, blue: 0.059)
        ),
        secondaryAccent: adaptiveColor(
            light: (red: 0.169, green: 0.357, blue: 0.518),
            dark: (red: 0.000, green: 0.898, blue: 0.639)
        ),
        tertiaryAccent: adaptiveColor(
            light: (red: 0.722, green: 0.227, blue: 0.176),
            dark: (red: 0.706, green: 1.000, blue: 0.224)
        ),
        playerAccent: Color(red: 0.200, green: 1.000, blue: 0.400),
        playerSecondaryAccent: Color(red: 0.000, green: 0.898, blue: 0.639),
        playerTertiaryAccent: Color(red: 0.706, green: 1.000, blue: 0.224),
        surfaceTop: adaptiveColor(
            light: (red: 0.949, green: 0.945, blue: 0.918),
            dark: (red: 0.012, green: 0.039, blue: 0.020)
        ),
        surfaceMid: adaptiveColor(
            light: (red: 0.902, green: 0.898, blue: 0.863),
            dark: (red: 0.035, green: 0.118, blue: 0.063)
        ),
        surfaceBottom: adaptiveColor(
            light: (red: 0.965, green: 0.961, blue: 0.933),
            dark: (red: 0.008, green: 0.024, blue: 0.012)
        )
    )

    // MARK: - Helpers

    private static func adaptiveColor(
        light: (red: Double, green: Double, blue: Double),
        dark: (red: Double, green: Double, blue: Double)
    ) -> Color {
        #if canImport(UIKit)
        Color(
            UIColor { traits in
                let components = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: components.red, green: components.green, blue: components.blue, alpha: 1.0)
            }
        )
        #elseif canImport(AppKit)
        Color(
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let components = isDark ? dark : light
                return NSColor(red: components.red, green: components.green, blue: components.blue, alpha: 1.0)
            }
        )
        #else
        Color(red: dark.red, green: dark.green, blue: dark.blue)
        #endif
    }
}
