//
//  FolderIconRevisionStore.swift
//  FichierKit
//
//  Created for FichierKit Storage.
//

import Foundation
import Observation

/// `@MainActor` observable revision counter incremented whenever a folder icon
/// (or ancestor subfolder fallback icon) is persisted to `MediaCacheManager`.
@Observable
@MainActor
public final class FolderIconRevisionStore {
    /// Shared global revision store observed by folder thumbnail views.
    public static let shared = FolderIconRevisionStore()

    /// Monotonically increasing revision counter.
    public private(set) var revision: Int = 0

    /// Creates a new revision store.
    public init() {}

    /// Increments `revision` so mounted folder views refresh their icons.
    public func bump() {
        revision &+= 1
    }
}
