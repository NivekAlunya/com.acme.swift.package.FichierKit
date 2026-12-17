//
//  NavigationBreadcrumb.swift
//  FichierKit
//
//  Created for FichierKit Navigation.
//

import Foundation

/// Represents a single segment in a hierarchical navigation breadcrumb trail.
public struct NavigationBreadcrumb<Destination: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    /// Stable identifier for SwiftUI `ForEach` rendering.
    public let id: String

    /// Display title for the breadcrumb segment.
    public let title: String

    /// Target destination to pop to, or `nil` when representing the root level.
    public let destination: Destination?

    /// Creates a breadcrumb segment.
    ///
    /// - Parameters:
    ///   - id: Unique stable identifier for the segment.
    ///   - title: User-visible segment title.
    ///   - destination: Stack destination, or `nil` for the root segment.
    public init(id: String, title: String, destination: Destination?) {
        self.id = id
        self.title = title
        self.destination = destination
    }
}
