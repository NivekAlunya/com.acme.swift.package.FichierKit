//
//  MediaDiskCacheActor.swift
//  FichierKit
//

import Foundation
import Wappn

/// Actor isolating all on-disk cache mutations, atomic writes, legacy file migrations, and eviction sweeps.
///
/// ### Architecture & Concurrency
/// - **Actor Isolation**: Guarantees mutually exclusive serial execution for filesystem mutations (writes, moves, removals),
///   preventing data corruption and race conditions between background eviction tasks and active file operations.
/// - **Structured Logging**: Replaces silent error swallowing with structured diagnostics via Wappn `log`.
public actor MediaDiskCacheActor {
    
    /// Global shared disk cache actor.
    public static let shared = MediaDiskCacheActor()
    
    /// Underlying file manager instance used exclusively within this actor.
    private let fileManager = FileManager()
    
    public init() {}
    
    // MARK: - Atomic Writes & Reads

    /// Reads binary data from the specified file URL isolated on the disk actor.
    ///
    /// - Parameter url: The file URL to read.
    /// - Returns: The data contents if the file exists and is readable, or `nil` otherwise.
    public func readData(from url: URL) -> Data? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }
    
    /// Atomically writes data to the specified destination URL.
    ///
    /// - Parameters:
    ///   - data: The binary payload to persist.
    ///   - url: The target file destination URL.
    /// - Throws: An error if directory creation or file writing fails.
    public func writeData(_ data: Data, to url: URL) throws {
        let parentDir = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDir.path) {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        try data.write(to: url, options: .atomic)
    }
    
    /// Safely moves a file from a legacy location to a new destination.
    ///
    /// If the destination file already exists, the legacy file is safely removed.
    ///
    /// - Parameters:
    ///   - sourceURL: Source file URL.
    ///   - destinationURL: Destination file URL.
    public func migrateFile(from sourceURL: URL, to destinationURL: URL) {
        guard fileManager.fileExists(atPath: sourceURL.path) else { return }
        
        if fileManager.fileExists(atPath: destinationURL.path) {
            do {
                try fileManager.removeItem(at: sourceURL)
                logd("Evicted duplicate legacy file at \(sourceURL.lastPathComponent)")
            } catch {
                loge("Failed to purge duplicate legacy file: \(error.localizedDescription)")
            }
            return
        }
        
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDir.path) {
            try? fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        
        do {
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            logi("Migrated legacy cache: \(sourceURL.lastPathComponent) -> \(destinationURL.lastPathComponent)")
        } catch {
            loge("Failed to migrate legacy cache: \(error.localizedDescription)")
        }
    }
    
    /// Safely deletes files at target URLs without throwing on missing items.
    ///
    /// - Parameter urls: Files to permanently purge.
    public func removeFiles(at urls: [URL]) {
        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else { continue }
            do {
                try fileManager.removeItem(at: url)
                logd("Purged cache file: \(url.lastPathComponent)")
            } catch {
                loge("Failed to purge cache file \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }
    
    /// Calculates the aggregate size of regular, non-hidden files across the provided directories
    /// (the same file set considered by eviction).
    ///
    /// - Parameter directories: Target cache directories.
    /// - Returns: Total size in bytes.
    public func calculateTotalSize(in directories: [URL]) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        let keySet = Set(keys)
        var total: Int64 = 0
        for dir in directories {
            guard let enumerator = fileManager.enumerator(
                at: dir,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: keySet),
                      values.isRegularFile == true else { continue }
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }
    
    /// Evicts oldest modified files (FIFO) within a directory until total size falls below `limitBytes`.
    ///
    /// - Parameters:
    ///   - directory: Target directory to sweep.
    ///   - limitBytes: Maximum allowed aggregate size in bytes.
    ///   - protectedURLs: File URLs that must be shielded from eviction.
    public func evictFilesIfNeeded(in directory: URL, limitBytes: Int64, keeping protectedURLs: Set<URL> = []) {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let now = Date()
        let normalizedProtectedURLs = Self.normalizeProtectedURLs(protectedURLs)
        var files: [(url: URL, size: Int64, date: Date)] = []
        var totalSize: Int64 = 0

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { continue }
            let fileSize = Int64(size)
            let date = values.contentModificationDate ?? Date.distantPast
            if fileURL.pathExtension == "part" {
                removeStalePartFile(at: fileURL, modified: date, now: now, normalizedProtectedURLs: normalizedProtectedURLs)
                continue
            }
            totalSize += fileSize
            files.append((url: fileURL, size: fileSize, date: date))
        }

        guard totalSize > limitBytes else { return }
        evictOldestFiles(files, totalSize: totalSize, limitBytes: limitBytes, keeping: normalizedProtectedURLs)
    }

    private func removeStalePartFile(at fileURL: URL, modified date: Date, now: Date, normalizedProtectedURLs: Set<URL>) {
        guard !Self.isProtected(fileURL, in: normalizedProtectedURLs), now.timeIntervalSince(date) > 3600 else { return }
        do {
            try fileManager.removeItem(at: fileURL)
        } catch {
            logd("Failed to remove stale part file \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private func evictOldestFiles(
        _ files: [(url: URL, size: Int64, date: Date)],
        totalSize: Int64,
        limitBytes: Int64,
        keeping normalizedProtectedURLs: Set<URL>
    ) {
        var remainingSize = totalSize
        // Sort oldest first (FIFO eviction)
        for file in files.sorted(by: { $0.date < $1.date }) {
            if remainingSize <= limitBytes { break }
            if Self.isProtected(file.url, in: normalizedProtectedURLs) { continue }
            do {
                try fileManager.removeItem(at: file.url)
                remainingSize -= file.size
            } catch {
                logd("Failed to evict file \(file.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }
    
    /// Removes legacy files matching `fileExtension` (case-insensitive) inside `directory`.
    public func removeFiles(in directory: URL, withExtension fileExtension: String) {
        let targetExt = fileExtension.lowercased()
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == targetExt,
                  (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            do {
                try fileManager.removeItem(at: fileURL)
            } catch {
                logd("Failed to remove legacy cache file \(fileURL.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }
    
    /// Clears all files in the designated directories, optionally sparing protected URLs.
    ///
    /// - Parameters:
    ///   - directories: The cache directories to purge and recreate.
    ///   - protectedURLs: URLs that must be preserved.
    public func clearDirectories(_ directories: [URL], protectedURLs: Set<URL> = []) {
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        let normalizedProtectedURLs = Self.normalizeProtectedURLs(protectedURLs)
        for dir in directories {
            if normalizedProtectedURLs.isEmpty {
                do {
                    try fileManager.removeItem(at: dir)
                } catch {
                    logd("Failed to remove cache directory \(dir.lastPathComponent): \(error.localizedDescription)")
                }
            } else {
                if let enumerator = fileManager.enumerator(at: dir, includingPropertiesForKeys: nil) {
                    for case let fileURL as URL in enumerator where !Self.isProtected(fileURL, in: normalizedProtectedURLs) {
                        do {
                            try fileManager.removeItem(at: fileURL)
                        } catch {
                            logd("Failed to remove file during clear \(fileURL.lastPathComponent): \(error.localizedDescription)")
                        }
                    }
                }
            }
            do {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: attributes)
            } catch {
                loge("Failed to recreate cache directory \(dir.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    /// Pre-resolves symlinks once per sweep so `/var/...` and `/private/var/...` spellings match in O(1).
    private static func normalizeProtectedURLs(_ protectedURLs: Set<URL>) -> Set<URL> {
        guard !protectedURLs.isEmpty else { return [] }
        var normalized = protectedURLs
        for url in protectedURLs {
            normalized.insert(url.resolvingSymlinksInPath())
        }
        return normalized
    }

    /// Compares URLs against a pre-normalized set so `/var/...` and `/private/var/...` spellings match.
    private static func isProtected(_ url: URL, in normalizedProtectedURLs: Set<URL>) -> Bool {
        guard !normalizedProtectedURLs.isEmpty else { return false }
        return normalizedProtectedURLs.contains(url)
            || normalizedProtectedURLs.contains(url.resolvingSymlinksInPath())
    }
}
