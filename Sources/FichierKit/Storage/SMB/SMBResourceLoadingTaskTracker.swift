//
//  SMBResourceLoadingTaskTracker.swift
//  FichierKit
//

import Foundation

/// Actor coordinating asynchronous tasks spawned by `SMBAVAssetResourceLoaderDelegate`.
///
/// Consumes lifecycle commands synchronously submitted via `AsyncStream` so `start`, `cancel`,
/// and `cancelAll` execute in exact FIFO order without unstructured `Task` reordering or
/// `ObjectIdentifier` pointer-reuse collisions.
actor SMBResourceLoadingTaskTracker {
    private var activeEntries: [(request: SMBResourceLoadingRequestBox, token: UInt64, task: Task<Void, Never>)] = []
    private var pendingCancellations: [SMBWeakRequestRef] = []
    private let maxCancelledCapacity = 64
    private var nextToken: UInt64 = 0
    private var isStopped = false

    private let continuation: AsyncStream<SMBResourceLoadingCommand>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: SMBResourceLoadingCommand.self)
        self.continuation = continuation
        Task.detached(priority: .userInitiated) { [weak self] in
            for await command in stream {
                guard let self else { break }
                await self.handle(command)
            }
        }
    }

    deinit {
        continuation.finish()
        for entry in activeEntries {
            entry.task.cancel()
        }
    }

    /// Synchronously enqueues a request operation in strict FIFO submission order.
    nonisolated func enqueueStart(
        request: SMBResourceLoadingRequestBox,
        isCancelled: Bool,
        onRejected: @Sendable @escaping () async -> Void,
        operation: @Sendable @escaping () async -> Void
    ) {
        continuation.yield(
            .start(
                request: request,
                isCancelled: isCancelled,
                onRejected: onRejected,
                operation: operation
            )
        )
    }

    /// Synchronously enqueues cancellation for the exact request object identity.
    nonisolated func enqueueCancel(request: SMBResourceLoadingRequestBox) {
        continuation.yield(.cancel(request: request))
    }

    /// Synchronously enqueues permanent shutdown and cancels all active requests.
    nonisolated func enqueueCancelAll() {
        continuation.yield(.cancelAll)
    }

    // MARK: - Command Processing

    private func handle(_ command: SMBResourceLoadingCommand) async {
        switch command {
        case .start(let request, let isCancelled, let onRejected, let operation):
            await handleStart(
                request: request,
                isCancelled: isCancelled,
                onRejected: onRejected,
                operation: operation
            )
        case .cancel(let request):
            handleCancel(request: request)
        case .cancelAll:
            handleCancelAll()
        }
    }

    private func handleStart(
        request: SMBResourceLoadingRequestBox,
        isCancelled: Bool,
        onRejected: @Sendable @escaping () async -> Void,
        operation: @Sendable @escaping () async -> Void
    ) async {
        pruneDeallocatedCancellations()
        if isStopped || isCancelled || consumePendingCancellation(for: request.object) {
            await onRejected()
            return
        }

        nextToken &+= 1
        let token = nextToken
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            await operation()
            await self?.remove(token: token)
        }
        activeEntries.append((request: request, token: token, task: task))
    }

    private func handleCancel(request: SMBResourceLoadingRequestBox) {
        pruneDeallocatedCancellations()
        if let index = activeEntries.lastIndex(where: { $0.request.object === request.object }) {
            let entry = activeEntries.remove(at: index)
            entry.task.cancel()
            return
        }
        guard !isStopped else { return }
        if !pendingCancellations.contains(where: { $0.object === request.object }) {
            pendingCancellations.append(SMBWeakRequestRef(request.object))
            if pendingCancellations.count > maxCancelledCapacity {
                pendingCancellations.removeFirst(pendingCancellations.count - maxCancelledCapacity)
            }
        }
    }

    private func handleCancelAll() {
        isStopped = true
        let entries = activeEntries
        activeEntries.removeAll()
        pendingCancellations.removeAll()
        for entry in entries {
            entry.task.cancel()
        }
    }

    private func remove(token: UInt64) {
        activeEntries.removeAll { $0.token == token }
    }

    private func consumePendingCancellation(for object: AnyObject) -> Bool {
        if let index = pendingCancellations.firstIndex(where: { $0.object === object }) {
            pendingCancellations.remove(at: index)
            return true
        }
        return false
    }

    private func pruneDeallocatedCancellations() {
        pendingCancellations.removeAll { $0.object == nil }
    }
}
