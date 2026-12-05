//
//  FichierResourceLoaderQueue.swift
//  FichierKit
//

import Foundation

/// Centralized GCD queue shared by `AVAssetResourceLoader` delegates across iOS, tvOS, and `FichierKit`.
public enum FichierResourceLoaderQueue: Sendable {
    // AVAssetResourceLoader.setDelegate(_:queue:) requires a GCD queue; no async API exists.
    // swiftlint:disable:next no_legacy_dispatch_queue
    public static let shared = DispatchQueue(
        label: "com.fichierkit.resourceloader",
        qos: .userInitiated
    )

    /// Creates a dedicated serial GCD queue for an active `AVPlayer` instance so playback
    /// `AVAssetResourceLoader` callbacks never wait behind thumbnail or metadata probes.
    // swiftlint:disable:next no_legacy_dispatch_queue
    public static func makePlayerQueue() -> DispatchQueue {
        // swiftlint:disable:next no_legacy_dispatch_queue
        DispatchQueue(
            label: "com.fichierkit.resourceloader.player.\(UUID().uuidString)",
            qos: .userInitiated
        )
    }
}
