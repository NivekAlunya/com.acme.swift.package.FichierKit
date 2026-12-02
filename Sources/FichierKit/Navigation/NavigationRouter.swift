//
//  NavigationRouter.swift
//  FichierKit
//
//  Created for FichierKit Navigation.
//

import Foundation
import Observation

/// Generic `@MainActor` navigation stack router managing a typed `NavigationStack` path.
///
/// Designed to bind directly to `NavigationStack(path: $router.path)` while supporting
/// programmatic push, pop, root reset, and path replacement operations.
@Observable
@MainActor
public final class NavigationRouter<Destination: Hashable & Sendable> {
    /// Ordered stack of pushed destinations above the root view.
    public var path: [Destination]

    /// `true` when the stack is at the root destination with no pushed items.
    public var isAtRoot: Bool {
        path.isEmpty
    }

    /// `true` when at least one destination can be popped from the stack.
    public var canGoBack: Bool {
        !path.isEmpty
    }

    /// Topmost destination on the stack, or `nil` when at the root.
    public var currentDestination: Destination? {
        path.last
    }

    /// Number of destinations currently pushed above the root.
    public var depth: Int {
        path.count
    }

    /// Creates a router with an optional initial path.
    ///
    /// - Parameter initialPath: Initial stack destinations. Defaults to an empty array.
    public init(initialPath: [Destination] = []) {
        self.path = initialPath
    }

    /// Pushes a destination onto the stack, ignoring duplicate consecutive pushes.
    ///
    /// - Parameter destination: Destination to append to the navigation path.
    public func push(_ destination: Destination) {
        guard path.last != destination else { return }
        path.append(destination)
    }

    /// Pops the topmost destination from the stack if one exists.
    ///
    /// - Returns: The removed destination, or `nil` if already at root.
    @discardableResult
    public func pop() -> Destination? {
        guard !path.isEmpty else { return nil }
        return path.removeLast()
    }

    /// Clears all pushed destinations and returns to the root view.
    public func popToRoot() {
        guard !path.isEmpty else { return }
        path.removeAll()
    }

    /// Pops destinations above the most recent occurrence of the given destination.
    ///
    /// Does nothing if the destination is not present in `path`.
    ///
    /// - Parameter destination: Target destination to reveal at the top of the stack.
    public func pop(to destination: Destination) {
        guard let targetIndex = path.lastIndex(of: destination) else { return }
        let nextIndex = path.index(after: targetIndex)
        guard nextIndex < path.endIndex else { return }
        path.removeSubrange(nextIndex..<path.endIndex)
    }

    /// Replaces the entire navigation path with a new sequence of destinations.
    ///
    /// Useful for deep-linking or synchronizing the stack when selecting a nested item
    /// from a sidebar tree.
    ///
    /// - Parameter destinations: New ordered destinations above root.
    public func replacePath(_ destinations: [Destination]) {
        guard path != destinations else { return }
        path = destinations
    }
}
