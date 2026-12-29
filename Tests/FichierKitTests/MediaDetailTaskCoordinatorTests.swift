//
//  MediaDetailTaskCoordinatorTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("MediaDetailTaskCoordinator Tests")
struct MediaDetailTaskCoordinatorTests {
    @Test("Stale cancelSubscriber and finish calls do not affect a newer task for the same key")
    func staleTokenDoesNotAffectNewerTask() async {
        let coordinator = MediaDetailTaskCoordinator()
        let key = "item-\(UUID().uuidString)"

        let first = await coordinator.task(for: key) {
            try? await Task.sleep(for: .seconds(5))
            return "first"
        }
        await coordinator.cancelSubscriber(for: key, token: first.token)

        let second = await coordinator.task(for: key) {
            try? await Task.sleep(for: .seconds(5))
            return "second"
        }
        #expect(second.token != first.token)

        // Late cleanup/cancellation from the first task must leave the second task intact.
        await coordinator.cancelSubscriber(for: key, token: first.token)
        await coordinator.finish(for: key, token: first.token)

        let reused = await coordinator.task(for: key) {
            "unexpected-third"
        }
        #expect(reused.token == second.token)
        #expect(!reused.task.isCancelled)

        // Clean up active task.
        second.task.cancel()
        await coordinator.finish(for: key, token: second.token)
    }
}
