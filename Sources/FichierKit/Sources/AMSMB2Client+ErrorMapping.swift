//
//  AMSMB2Client+ErrorMapping.swift
//  FichierKit
//

import Foundation

extension AMSMB2Client {
    /// Determines whether an error indicates a severed connection, dropped socket, or reset session.
    static func isConnectionResetError(_ error: Error) -> Bool {
        if let posix = error as? POSIXError {
            switch posix.code {
            case .ECONNRESET, .ECONNABORTED, .ENOTCONN, .EPIPE, .ENETRESET, .ESHUTDOWN, .EHOSTDOWN, .EHOSTUNREACH, .ENETUNREACH:
                return true
            default:
                break
            }
        }
        let desc = error.localizedDescription.lowercased()
        if desc.contains("connection reset") ||
           desc.contains("broken pipe") ||
           desc.contains("not connected") ||
           desc.contains("status_connection_reset") ||
           desc.contains("status_connection_disconnected") ||
           desc.contains("status_network_name_deleted") ||
           desc.contains("status_user_session_deleted") ||
           desc.contains("0xc000020d") ||
           desc.contains("0xc000020c") ||
           desc.contains("0xc00000c9") ||
           desc.contains("0xc0000203") {
            return true
        }
        return false
    }

    /// Determines whether an SMB error is transient or caused by an idle drive spinning up,
    /// so the operation should be retried with escalating backoff before giving up.
    func isSpinUpOrTransientError(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let smbError = error as? SMBError {
            switch smbError {
            case .timeout, .unreachable:
                return true
            case .badCredentials, .noShares, .shareNotFound:
                return false
            case .unknown(let desc):
                let lower = desc.lowercased()
                return Self.containsSpinUpKeyword(lower)
            }
        }
        if let posix = error as? POSIXError {
            switch posix.code {
            case .ETIMEDOUT, .EIO, .EAGAIN, .EBUSY, .EINTR:
                return true
            case .EACCES, .EPERM, .EAUTH, .ENOENT:
                return false
            default:
                break
            }
        }
        if Self.isConnectionResetError(error) {
            return true
        }
        let desc = error.localizedDescription.lowercased()
        return Self.containsSpinUpKeyword(desc)
    }

    static func containsSpinUpKeyword(_ desc: String) -> Bool {
        if desc.contains("query directory failed") { return true }
        if desc.contains("status_io_timeout") || desc.contains("0xc00000b5") || desc.contains("0x000000b5") { return true }
        if desc.contains("status_device_not_ready") || desc.contains("0xc00000a3") || desc.contains("0x000000a3") { return true }
        if desc.contains("status_device_busy") || desc.contains("0xc000009a") || desc.contains("0x0000009a") { return true }
        if desc.contains("status_device_off_line") { return true }
        if desc.contains("status_device_data_error") || desc.contains("0xc000009c") || desc.contains("0x0000009c") { return true }
        if desc.contains("status_logical_disk_error") || desc.contains("0xc00000b7") { return true }
        if desc.contains("timed out") || desc.contains("timeout") { return true }
        if desc.contains("not ready") || desc.contains("busy") || desc.contains("spin") { return true }
        if desc.contains("input/output error") || desc.contains("i/o error") { return true }
        return false
    }

    /// Atomically publishes a finished download. `replaceItemAt` swaps an existing file in one step,
    /// so concurrent readers never observe a partially written destination.
    static func installCompletedFile(from tempURL: URL, to destinationURL: URL) throws {
        do {
            try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            _ = try FileManager.default.replaceItemAt(
                destinationURL,
                withItemAt: tempURL,
                backupItemName: nil,
                options: []
            )
        }
    }

    func mapError(_ error: Error, share: String?) -> SMBError {
        if let smbError = error as? SMBError {
            return smbError
        }
        if let posix = error as? POSIXError {
            return mapPOSIXError(posix, share: share)
        }
        return mapErrorMessage(error.localizedDescription)
    }

    func mapPOSIXError(_ posix: POSIXError, share: String?) -> SMBError {
        switch posix.code {
        case .EACCES, .EPERM, .EAUTH:
            return .badCredentials
        case .ETIMEDOUT:
            return .timeout
        case .ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .ENOTCONN, .EHOSTDOWN:
            return .unreachable(server.host)
        case .ENOENT:
            if let share {
                return .shareNotFound(share)
            }
            return .unknown(posix.localizedDescription)
        default:
            return .unknown(posix.localizedDescription)
        }
    }

    func mapErrorMessage(_ localizedDescription: String) -> SMBError {
        // Fallback heuristic: AMSMB2 surfaces some libsmb2 failures as plain `NSError`s with only a
        // localized message, so classify by keyword. Order matters ("timed out" before generic "connect").
        let desc = localizedDescription.lowercased()
        let authKeywords = ["auth", "logon", "credential", "permission"]
        if authKeywords.contains(where: desc.contains) {
            return .badCredentials
        }
        let timeoutKeywords = ["timed out", "timeout", "status_io_timeout", "0xc00000b5"]
        if timeoutKeywords.contains(where: desc.contains) {
            return .timeout
        }
        let unreachableKeywords = ["connect", "unreachable", "refused", "host"]
        if unreachableKeywords.contains(where: desc.contains) {
            return .unreachable(server.host)
        }
        return .unknown(localizedDescription)
    }

    static func normalizeRelativePath(_ path: String) -> String {
        var trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed == "." {
            trimmed = ""
        }
        return trimmed
    }
}
