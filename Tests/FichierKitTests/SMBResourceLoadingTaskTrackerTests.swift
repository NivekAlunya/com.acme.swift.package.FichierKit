//
//  SMBResourceLoadingTaskTrackerTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("SMBResourceLoadingTaskTracker Tests")
struct SMBResourceLoadingTaskTrackerTests {
    private final class Token: NSObject, Sendable {}

    @Test("Out-of-order enqueueCancel before enqueueStart prevents operation from starting")
    func cancelBeforeStartPreventsExecution() async {
        let tracker = SMBResourceLoadingTaskTracker()
        let token = Token()
        let box = SMBResourceLoadingRequestBox(token)
        let started = FlagRecorder()
        let rejected = FlagRecorder()

        tracker.enqueueCancel(request: box)
        tracker.enqueueStart(
            request: box,
            isCancelled: false,
            onRejected: { await rejected.mark() },
            operation: { await started.mark() }
        )

        for _ in 0..<50 {
            if await rejected.wasCalled { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await rejected.wasCalled)
        #expect(!(await started.wasCalled))
    }

    @Test("enqueueCancel cancels only the matching active in-flight task")
    func cancelActiveTaskPropagatesCancellation() async {
        let tracker = SMBResourceLoadingTaskTracker()
        let boxA = SMBResourceLoadingRequestBox(Token())
        let boxB = SMBResourceLoadingRequestBox(Token())
        let startedA = FlagRecorder()
        let sawCancellationA = FlagRecorder()
        let completedB = FlagRecorder()

        tracker.enqueueStart(
            request: boxA,
            isCancelled: false,
            onRejected: {},
            operation: {
                await startedA.mark()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                await sawCancellationA.mark()
            }
        )
        tracker.enqueueStart(
            request: boxB,
            isCancelled: false,
            onRejected: {},
            operation: {
                try? await Task.sleep(for: .milliseconds(25))
                if !Task.isCancelled {
                    await completedB.mark()
                }
            }
        )

        for _ in 0..<50 {
            if await startedA.wasCalled { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        tracker.enqueueCancel(request: boxA)

        for _ in 0..<50 {
            let isACancelled = await sawCancellationA.wasCalled
            let isBCompleted = await completedB.wasCalled
            if isACancelled && isBCompleted { break }
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(await sawCancellationA.wasCalled)
        #expect(await completedB.wasCalled)
    }

    @Test("enqueueCancelAll stops tracker and rejects subsequent enqueueStart calls")
    func cancelAllStopsSubsequentTasks() async {
        let tracker = SMBResourceLoadingTaskTracker()
        let box = SMBResourceLoadingRequestBox(Token())
        let rejectedAfterStop = FlagRecorder()
        let ranAfterStop = FlagRecorder()

        tracker.enqueueCancelAll()
        tracker.enqueueStart(
            request: box,
            isCancelled: false,
            onRejected: { await rejectedAfterStop.mark() },
            operation: { await ranAfterStop.mark() }
        )

        for _ in 0..<50 {
            if await rejectedAfterStop.wasCalled { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await rejectedAfterStop.wasCalled)
        #expect(!(await ranAfterStop.wasCalled))
    }

    @Test("Deallocated cancellation refs are pruned so new objects are never wrongly rejected")
    func prunesDeallocatedCancellationRefs() async {
        let tracker = SMBResourceLoadingTaskTracker()
        do {
            let ephemeral = SMBResourceLoadingRequestBox(Token())
            tracker.enqueueCancel(request: ephemeral)
        }
        let fresh = SMBResourceLoadingRequestBox(Token())
        let ran = FlagRecorder()
        let rejected = FlagRecorder()

        tracker.enqueueStart(
            request: fresh,
            isCancelled: false,
            onRejected: { await rejected.mark() },
            operation: { await ran.mark() }
        )

        for _ in 0..<50 {
            if await ran.wasCalled { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await ran.wasCalled)
        #expect(!(await rejected.wasCalled))
    }
}
