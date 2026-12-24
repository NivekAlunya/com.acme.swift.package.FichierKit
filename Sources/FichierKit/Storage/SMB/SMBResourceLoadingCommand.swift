//
//  SMBResourceLoadingCommand.swift
//  FichierKit
//

import Foundation

/// FIFO command serialized into `SMBResourceLoadingTaskTracker` via `AsyncStream`.
enum SMBResourceLoadingCommand: Sendable {
    case start(
        request: SMBResourceLoadingRequestBox,
        isCancelled: Bool,
        onRejected: @Sendable () async -> Void,
        operation: @Sendable () async -> Void
    )
    case cancel(request: SMBResourceLoadingRequestBox)
    case cancelAll
}
