//
//  FichierThemeTests.swift
//  FichierKitTests
//

import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
@testable import FichierKit

@Suite("FichierTheme Brand Colors")
struct FichierThemeTests {
    #if canImport(UIKit)
    @Test("Brand semantic colors resolve to distinct values and adapt for light/dark traits")
    func brandColorsAdaptForLightAndDarkTraits() {
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)

        let lightAccent = UIColor(FichierTheme.accent).resolvedColor(with: lightTraits)
        let darkAccent = UIColor(FichierTheme.accent).resolvedColor(with: darkTraits)
        #expect(lightAccent != darkAccent)

        let lightSecondary = UIColor(FichierTheme.secondaryAccent).resolvedColor(with: lightTraits)
        let darkSecondary = UIColor(FichierTheme.secondaryAccent).resolvedColor(with: darkTraits)
        #expect(lightSecondary != darkSecondary)

        let lightTertiary = UIColor(FichierTheme.tertiaryAccent).resolvedColor(with: lightTraits)
        let darkTertiary = UIColor(FichierTheme.tertiaryAccent).resolvedColor(with: darkTraits)
        #expect(lightTertiary != darkTertiary)

        #expect(lightAccent != lightSecondary)
        #expect(lightAccent != lightTertiary)
        #expect(lightSecondary != lightTertiary)
        #expect(darkAccent != darkSecondary)
        #expect(darkAccent != darkTertiary)
        #expect(darkSecondary != darkTertiary)
    }
    #elseif canImport(AppKit)
    private func resolvedSRGB(_ color: Color, with appearance: NSAppearance) -> NSColor? {
        var result: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            result = NSColor(color).usingColorSpace(.sRGB)
        }
        return result
    }

    @Test("Brand semantic colors resolve to distinct sRGB values and adapt between Aqua and Dark Aqua")
    func brandColorsAdaptForMacOSAppearances() throws {
        let light = try #require(NSAppearance(named: .aqua))
        let dark = try #require(NSAppearance(named: .darkAqua))

        let lightAccent = try #require(resolvedSRGB(FichierTheme.accent, with: light))
        let darkAccent = try #require(resolvedSRGB(FichierTheme.accent, with: dark))
        #expect(lightAccent != darkAccent)

        let lightSecondary = try #require(resolvedSRGB(FichierTheme.secondaryAccent, with: light))
        let darkSecondary = try #require(resolvedSRGB(FichierTheme.secondaryAccent, with: dark))
        #expect(lightSecondary != darkSecondary)

        let lightTertiary = try #require(resolvedSRGB(FichierTheme.tertiaryAccent, with: light))
        let darkTertiary = try #require(resolvedSRGB(FichierTheme.tertiaryAccent, with: dark))
        #expect(lightTertiary != darkTertiary)

        #expect(lightAccent != lightSecondary)
        #expect(lightAccent != lightTertiary)
        #expect(lightSecondary != lightTertiary)
        #expect(darkAccent != darkSecondary)
        #expect(darkAccent != darkTertiary)
        #expect(darkSecondary != darkTertiary)
    }
    #endif

    @Test("Atmospheric background gradient and view modifier instantiate cleanly")
    @MainActor
    func atmosphericBackgroundInstantiates() {
        _ = FichierTheme.atmosphericBackground
        _ = Text("Preview").fichierAtmosphericBackground()
    }

    #if canImport(UIKit)
    @Test("All theme skins resolve distinct semantic colors for light and dark schemes")
    func allSkinsResolveDistinctLightAndDarkColors() {
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)

        for skin in FichierThemeSkin.allCases {
            let lightPalette = skin.palette(for: .light)
            let darkPalette = skin.palette(for: .dark)

            let lightAccent = UIColor(lightPalette.accent).resolvedColor(with: lightTraits)
            let lightSecondary = UIColor(lightPalette.secondaryAccent).resolvedColor(with: lightTraits)
            let lightTertiary = UIColor(lightPalette.tertiaryAccent).resolvedColor(with: lightTraits)

            let darkAccent = UIColor(darkPalette.accent).resolvedColor(with: darkTraits)
            let darkSecondary = UIColor(darkPalette.secondaryAccent).resolvedColor(with: darkTraits)
            let darkTertiary = UIColor(darkPalette.tertiaryAccent).resolvedColor(with: darkTraits)

            #expect(lightAccent != lightSecondary)
            #expect(lightAccent != lightTertiary)
            #expect(darkAccent != darkSecondary)
            #expect(darkAccent != darkTertiary)
        }

        for adaptivePreset in [FichierThemePalette.classic, .matrix] {
            let lightAccent = UIColor(adaptivePreset.accent).resolvedColor(with: lightTraits)
            let darkAccent = UIColor(adaptivePreset.accent).resolvedColor(with: darkTraits)
            #expect(lightAccent != darkAccent)
        }
    }
    #endif

    @Test("FichierThemeStore persists selected skin and appearance mode")
    @MainActor
    func themeStorePersistsSelections() throws {
        let suiteName = "FichierThemeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FichierThemeStore(userDefaults: defaults)
        #expect(store.skin == .classic)
        #expect(store.appearanceMode == .system)

        store.skin = .matrix
        store.appearanceMode = .light

        let reloaded = FichierThemeStore(userDefaults: defaults)
        #expect(reloaded.skin == .matrix)
        #expect(reloaded.appearanceMode == .light)
        #expect(reloaded.skin.palette(for: .light) == .macintosh1984)
    }

    @Test("FichierAppearanceMode maps to expected SwiftUI ColorScheme")
    func appearanceModeMapsToColorScheme() {
        #expect(FichierAppearanceMode.system.colorScheme == nil)
        #expect(FichierAppearanceMode.light.colorScheme == .light)
        #expect(FichierAppearanceMode.dark.colorScheme == .dark)
    }

    @Test("Matrix skin resolves Macintosh 1984 palette in light mode and Apple II Matrix in dark mode")
    func matrixSkinResolvesLightMacintoshAndDarkMatrix() {
        let lightPalette = FichierThemeSkin.matrix.palette(for: .light)
        let darkPalette = FichierThemeSkin.matrix.palette(for: .dark)

        #expect(lightPalette == .macintosh1984)
        #expect(darkPalette == .appleIIMatrix)
        #expect(lightPalette != darkPalette)
        #expect(lightPalette.playerSecondaryAccent != darkPalette.playerSecondaryAccent)
        #expect(lightPalette.playerTertiaryAccent != darkPalette.playerTertiaryAccent)
    }
}
