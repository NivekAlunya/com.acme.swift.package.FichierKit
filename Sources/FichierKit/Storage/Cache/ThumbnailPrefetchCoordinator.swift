//
//  ThumbnailPrefetchCoordinator.swift
//  FichierKit
//
//

import Foundation

/// `@MainActor` gate that pauses uncached visible thumbnail generation while a scroll view is
/// actively scrolling, resuming immediately when scrolling reaches `.idle`.
@MainActor
public final class ThumbnailPrefetchCoordinator {
    public static let shared = ThumbnailPrefetchCoordinator()

    private static let defaultSourceID = UUID()

    private let idleWatchdogTimeout: Duration
    private var activeScrollSources: Set<UUID> = []
    private var scrollIdleWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var activeVisibleLoads: Int = 0
    private var backgroundIdleWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var idleWatchdogs: [UUID: Task<Void, Never>] = [:]

    private var isScrolling: Bool { !activeScrollSources.isEmpty }
    private var isBackgroundIdle: Bool { !isScrolling && activeVisibleLoads == 0 }

    public init(idleWatchdogTimeout: Duration = .milliseconds(800)) {
        self.idleWatchdogTimeout = idleWatchdogTimeout
    }

    /// Updates scroll activity state for a specific view source synchronously on `@MainActor`.
    /// When no active scrolling sources remain, immediately resumes any waiting visible thumbnail loads.
    ///
    /// A per-source watchdog automatically clears the scrolling state if `.idle` is not reported
    /// within `idleWatchdogTimeout` (for example during focus-driven tvOS scroll animations).
    public func setScrolling(_ scrolling: Bool, sourceID: UUID? = nil) {
        let id = sourceID ?? Self.defaultSourceID
        let wasScrolling = isScrolling
        if scrolling {
            activeScrollSources.insert(id)
            scheduleIdleWatchdog(for: id)
        } else {
            idleWatchdogs.removeValue(forKey: id)?.cancel()
            activeScrollSources.remove(id)
        }
        if wasScrolling && !isScrolling {
            let waiters = Array(scrollIdleWaiters.values)
            scrollIdleWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
            resumeBackgroundWaitersIfIdle()
        }
    }

    /// Marks an uncached visible cell thumbnail load as active so background pre-generation pauses.
    public func beginVisibleLoad() {
        activeVisibleLoads += 1
    }

    /// Marks an active visible cell thumbnail load as finished, resuming background pre-generation when idle.
    public func endVisibleLoad() {
        activeVisibleLoads = max(0, activeVisibleLoads - 1)
        resumeBackgroundWaitersIfIdle()
    }

    private func resumeBackgroundWaitersIfIdle() {
        guard isBackgroundIdle, !backgroundIdleWaiters.isEmpty else { return }
        let waiters = Array(backgroundIdleWaiters.values)
        backgroundIdleWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func scheduleIdleWatchdog(for sourceID: UUID) {
        idleWatchdogs.removeValue(forKey: sourceID)?.cancel()
        let timeout = idleWatchdogTimeout
        idleWatchdogs[sourceID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.setScrolling(false, sourceID: sourceID)
        }
    }

    /// Suspends while the user is actively scrolling so fast-scrolled cells don't saturate SMB sockets.
    /// Returns immediately if scroll is already idle or the task is cancelled.
    public func waitUntilScrollIdle() async {
        while isScrolling && !Task.isCancelled {
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if !isScrolling || Task.isCancelled {
                        continuation.resume()
                    } else {
                        scrollIdleWaiters[waiterID] = continuation
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    if let waiter = self?.scrollIdleWaiters.removeValue(forKey: waiterID) {
                        waiter.resume()
                    }
                }
            }
        }
    }

    /// Suspends until scrolling is idle and all visible thumbnail loads have finished.
    /// Returns immediately when already idle or if the task is cancelled.
    public func waitUntilIdleForBackground() async {
        while !isBackgroundIdle && !Task.isCancelled {
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if isBackgroundIdle || Task.isCancelled {
                        continuation.resume()
                    } else {
                        backgroundIdleWaiters[waiterID] = continuation
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    if let waiter = self?.backgroundIdleWaiters.removeValue(forKey: waiterID) {
                        waiter.resume()
                    }
                }
            }
        }
    }
}
