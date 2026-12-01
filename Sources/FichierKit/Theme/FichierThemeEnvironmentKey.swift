//
//  FichierThemeEnvironmentKey.swift
//  FichierKit
//

import SwiftUI

private struct FichierThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: FichierThemePalette = .classic
}

public extension EnvironmentValues {
    /// Active `FichierThemePalette` injected at the application root.
    var fichierTheme: FichierThemePalette {
        get { self[FichierThemeEnvironmentKey.self] }
        set { self[FichierThemeEnvironmentKey.self] = newValue }
    }
}
