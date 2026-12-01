//
//  FichierThemeStore.swift
//  FichierKit
//

import Foundation
import Observation

/// Observable store that persists the user's selected `FichierThemeSkin` and `FichierAppearanceMode`.
@Observable
@MainActor
public final class FichierThemeStore: FichierThemeStoreProtocol {
    // MARK: - Constants

    private enum StorageKey {
        static let skin = "fichier_theme_skin"
        static let appearanceMode = "fichier_appearance_mode"
    }

    /// Shared application-wide theme store backed by `UserDefaults.standard`.
    public static let shared = FichierThemeStore()

    // MARK: - State

    /// Active visual skin; persisted automatically on change.
    public var skin: FichierThemeSkin {
        didSet {
            userDefaults.set(skin.rawValue, forKey: StorageKey.skin)
        }
    }

    /// Active color scheme override; persisted automatically on change.
    public var appearanceMode: FichierAppearanceMode {
        didSet {
            userDefaults.set(appearanceMode.rawValue, forKey: StorageKey.appearanceMode)
        }
    }

    /// Resolved color palette for the active skin.
    public var palette: FichierThemePalette {
        skin.palette
    }

    private let userDefaults: UserDefaults

    // MARK: - Initialization

    /// Creates a theme store backed by the provided `UserDefaults` instance.
    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let rawSkin = userDefaults.string(forKey: StorageKey.skin),
           let storedSkin = FichierThemeSkin(rawValue: rawSkin) {
            self.skin = storedSkin
        } else {
            self.skin = .classic
        }

        if let rawAppearance = userDefaults.string(forKey: StorageKey.appearanceMode),
           let storedAppearance = FichierAppearanceMode(rawValue: rawAppearance) {
            self.appearanceMode = storedAppearance
        } else {
            self.appearanceMode = .system
        }
    }
}
