//
//  FichierAtmosphericBackgroundModifier.swift
//  FichierKit
//

import SwiftUI

/// Applies the active `FichierThemePalette` atmospheric gradient on tvOS, in dark mode on iOS/macOS,
/// and in light mode when required by the active skin (such as Macintosh 1984).
public struct FichierAtmosphericBackgroundModifier: ViewModifier {
    @Environment(\.fichierTheme) private var theme
    #if !os(tvOS)
    @Environment(\.colorScheme) private var colorScheme
    @Environment(FichierThemeStore.self) private var themeStore: FichierThemeStore?
    #endif

    public init() {}

    public func body(content: Content) -> some View {
        content.background {
            #if os(tvOS)
            theme.atmosphericBackground
                .ignoresSafeArea()
            #else
            let effectiveScheme = themeStore?.appearanceMode.colorScheme ?? colorScheme
            if theme.showsAtmosphericBackground(in: effectiveScheme) {
                theme.atmosphericBackground
                    .ignoresSafeArea()
            }
            #endif
        }
    }
}

public extension View {
    /// Applies the active theme's atmospheric background gradient when appropriate for the platform and color scheme.
    func fichierAtmosphericBackground() -> some View {
        modifier(FichierAtmosphericBackgroundModifier())
    }
}
