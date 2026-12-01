//
//  FichierAppearanceMode.swift
//  FichierKit
//

import SwiftUI

/// User-selectable color scheme override for Fichier.
public enum FichierAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    /// Follows the operating system appearance setting.
    case system

    /// Forces light mode across the application.
    case light

    /// Forces dark mode across the application.
    case dark

    public var id: String { rawValue }

    /// Corresponding SwiftUI `ColorScheme` override, or `nil` to follow the system.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}
