//
//  FichierThemeSwatchView.swift
//  FichierKit
//

import SwiftUI

/// Horizontal triad of color dots previewing a `FichierThemePalette`'s primary, secondary, and tertiary accents.
public struct FichierThemeSwatchView: View {
    public let palette: FichierThemePalette
    public let dotSize: CGFloat
    public let spacing: CGFloat

    public init(palette: FichierThemePalette, dotSize: CGFloat = 10, spacing: CGFloat = 4) {
        self.palette = palette
        self.dotSize = dotSize
        self.spacing = spacing
    }

    public var body: some View {
        HStack(spacing: spacing) {
            Circle()
                .fill(palette.accent)
                .frame(width: dotSize, height: dotSize)
            Circle()
                .fill(palette.secondaryAccent)
                .frame(width: dotSize, height: dotSize)
            Circle()
                .fill(palette.tertiaryAccent)
                .frame(width: dotSize, height: dotSize)
        }
        .accessibilityHidden(true)
    }
}
