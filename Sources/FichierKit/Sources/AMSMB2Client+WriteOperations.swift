//
//  AMSMB2Client+WriteOperations.swift
//  FichierKit
//

import Foundation
import AMSMB2

extension AMSMB2Client {
    static func validatePathComponents(_ path: String) throws {
        if path.contains("\\") {
            throw FileOperationError.invalidName(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            let str = String(component).trimmingCharacters(in: .whitespacesAndNewlines)
            if str.isEmpty || str == "." || str == ".." || str.contains(":") {
                throw FileOperationError.invalidName(String(component))
            }
        }
    }

    static func isPermanentFilesystemError(_ error: Error) -> Bool {
        if let posix = error as? POSIXError {
            switch posix.code {
            case .ENOENT, .EACCES, .EPERM, .EEXIST, .ENOTDIR, .EISDIR, .EINVAL, .ENOTEMPTY:
                return true
            default:
                return false
            }
        }
        return false
    }

    func withWriteRetry(
        share: String,
        existingItemName: String? = nil,
        operation: (any SMB2SessionProtocol) async throws -> Void
    ) async throws {
        let maxAttempts = 2
        var lastError: Error?

        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            do {
                let mgr = try await ensureConnected(to: share, forceReconnect: attempt > 1)
                try Task.checkCancellation()
                try await operation(mgr)
                directorySnapshot = nil
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch let fileOp as FileOperationError {
                throw fileOp
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let itemName = existingItemName {
                    if let posix = error as? POSIXError, posix.code == .EEXIST {
                        throw FileOperationError.itemAlreadyExists(itemName)
                    }
                    let desc = error.localizedDescription.lowercased()
                    if desc.contains("exists") || desc.contains("already") {
                        throw FileOperationError.itemAlreadyExists(itemName)
                    }
                }
                if Self.isPermanentFilesystemError(error) {
                    throw mapError(error, share: share)
                }
                connectedShare = nil
                lastError = error
                if attempt < maxAttempts {
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
        }

        throw mapError(lastError ?? SMBError.unreachable(server.host), share: share)
    }

    func performCreateDirectory(share: String, path: String) async throws {
        let normalized = Self.normalizeRelativePath(path)
        guard !normalized.isEmpty else {
            throw FileOperationError.invalidName(path)
        }
        try Self.validatePathComponents(normalized)
        let folderName = String(normalized.split(separator: "/").last ?? "")

        try await withWriteRetry(share: share, existingItemName: folderName) { mgr in
            try await mgr.createDirectory(atPath: normalized)
        }
    }

    func performRemoveItem(share: String, path: String) async throws {
        let normalized = Self.normalizeRelativePath(path)
        guard !normalized.isEmpty else {
            throw FileOperationError.invalidName(path)
        }
        try Self.validatePathComponents(normalized)

        try await withWriteRetry(share: share) { mgr in
            try await mgr.removeItem(atPath: normalized)
        }
    }

    func performMoveItem(share: String, fromPath: String, toPath: String) async throws {
        let normFrom = Self.normalizeRelativePath(fromPath)
        let normTo = Self.normalizeRelativePath(toPath)
        guard !normFrom.isEmpty else {
            throw FileOperationError.invalidName(fromPath)
        }
        guard !normTo.isEmpty else {
            throw FileOperationError.invalidName(toPath)
        }
        try Self.validatePathComponents(normFrom)
        try Self.validatePathComponents(normTo)

        // Already in destination
        if normFrom == normTo {
            throw FileOperationError.alreadyInDestination
        }

        // Cannot move into self or child folder
        if normTo.hasPrefix(normFrom + "/") {
            throw FileOperationError.cannotMoveIntoSelf
        }

        let itemName = String(normTo.split(separator: "/").last ?? "")

        try await withWriteRetry(share: share, existingItemName: itemName) { mgr in
            try await mgr.moveItem(atPath: normFrom, toPath: normTo)
        }
    }
}
