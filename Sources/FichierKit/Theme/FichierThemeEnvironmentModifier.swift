//
//  FichierThemeEnvironmentModifier.swift
//  FichierKit
//

import SwiftUI

/// Injects the resolved `FichierThemePalette` for the current application `ColorScheme` and `FichierThemeStore`.
public struct FichierThemeEnvironmentModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private let themeStore: FichierThemeStore

    public init(themeStore: FichierThemeStore) {
        self.themeStore = themeStore
    }

    public func body(content: Content) -> some View {
        let effectiveScheme = themeStore.appearanceMode.colorScheme ?? colorScheme
        let resolvedPalette = themeStore.skin.palette(for: effectiveScheme)
        content
            .environment(themeStore)
            .environment(\.fichierTheme, resolvedPalette)
            .tint(resolvedPalette.accent)
    }
}

public extension View {
    /// Applies `FichierThemeStore`, resolved `\.fichierTheme`, and `.tint` for the active appearance.
    func fichierThemeRoot(store: FichierThemeStore) -> some View {
        modifier(FichierThemeEnvironmentModifier(themeStore: store))
    }
}
