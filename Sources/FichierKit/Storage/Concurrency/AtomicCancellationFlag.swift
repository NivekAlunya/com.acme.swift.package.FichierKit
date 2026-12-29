//
//  AtomicCancellationFlag.swift
//  FichierKit
//

import Synchronization

/// Lock-free cancellation flag bridging Swift structured cancellation into synchronous
/// foreign callbacks (`libsmb2`, PhotoKit) that execute outside a Swift `Task` context.
final class AtomicCancellationFlag: Sendable {
    private let flag = Atomic<Bool>(false)

    var isCancelled: Bool {
        flag.load(ordering: .relaxed)
    }

    func cancel() {
        flag.store(true, ordering: .relaxed)
    }
}
