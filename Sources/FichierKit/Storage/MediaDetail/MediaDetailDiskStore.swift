//
//  MediaDetailDiskStore.swift
//  FichierKit
//
//

import Foundation

/// Actor persisting resolved media detail strings (durations, resolutions, page counts)
/// to disk with atomic writes so folder re-entries avoid re-probing over SMB.
///
/// Write coalescing is owned by `MediaDetailStore`; this actor only serializes the file I/O.
public actor MediaDetailDiskStore {
    public static let maxPersistedEntries = 5000

    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    /// Computes a path-independent persistence key from item metadata when available,
    /// falling back to `item.id` when `size` or `modifiedDate` is missing.
    public nonisolated static func persistenceKey(for item: MediaSourceItem) -> String {
        guard item.size > 0, let modifiedDate = item.modifiedDate, !item.name.isEmpty else {
            return item.id
        }
        let modifiedSeconds = Int64(modifiedDate.timeIntervalSince1970)
        return "\(item.sourceID ?? "")|\(item.smbShare ?? "")::\(item.name)|\(item.size)|\(modifiedSeconds)"
    }

    /// Loads previously persisted detail strings synchronously once during store initialization.
    public nonisolated static func loadSnapshot(from fileURL: URL? = nil) -> [String: String] {
        let targetURL = fileURL ?? defaultFileURL()
        guard let data = try? Data(contentsOf: targetURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private nonisolated static func defaultFileURL() -> URL {
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return cachesDir
            .appendingPathComponent("MediaDetails", isDirectory: true)
            .appendingPathComponent("details.json")
    }

    /// Atomically persists `snapshot`, trimming it to `maxPersistedEntries`.
    public func writeNow(_ snapshot: [String: String]) {
        let bounded = snapshot.count > Self.maxPersistedEntries
            ? Dictionary(uniqueKeysWithValues: snapshot.prefix(Self.maxPersistedEntries).map { ($0.key, $0.value) })
            : snapshot
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(bounded) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    /// Removes the persisted detail file.
    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
