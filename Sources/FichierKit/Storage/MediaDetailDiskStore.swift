//
//  MediaDetailDiskStore.swift
//  FichierKit
//
//

import Foundation

/// Actor persisting resolved media detail strings (durations, resolutions, page counts)
/// to disk with debounced atomic writes so folder re-entries avoid re-probing over SMB.
public actor MediaDetailDiskStore {
    public static let maxPersistedEntries = 5000

    private let fileURL: URL
    private var pendingSaveTask: Task<Void, Never>?
    private var pendingSnapshot: [String: String]?

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = cachesDir
                .appendingPathComponent("MediaDetails", isDirectory: true)
                .appendingPathComponent("details.json")
        }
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

    /// Schedules a non-starving coalesced atomic write of the latest detail snapshot to disk.
    public func scheduleSave(_ snapshot: [String: String]) {
        pendingSnapshot = snapshot
        guard pendingSaveTask == nil else { return }
        pendingSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let latest = self.pendingSnapshot
            self.pendingSaveTask = nil
            self.pendingSnapshot = nil
            if let latest {
                self.writeSnapshot(latest)
            }
        }
    }

    /// Cancels any scheduled write and atomically persists `snapshot` immediately.
    public func writeNow(_ snapshot: [String: String]) {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        pendingSnapshot = nil
        writeSnapshot(snapshot)
    }

    /// Removes the persisted detail file and cancels any pending write.
    public func clear() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        pendingSnapshot = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func writeSnapshot(_ snapshot: [String: String]) {
        var bounded = snapshot
        if bounded.count > Self.maxPersistedEntries {
            let excess = bounded.count - Self.maxPersistedEntries
            for key in bounded.keys.prefix(excess) {
                bounded.removeValue(forKey: key)
            }
        }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(bounded) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
