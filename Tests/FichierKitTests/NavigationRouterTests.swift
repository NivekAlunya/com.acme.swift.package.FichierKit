//
//  NavigationRouterTests.swift
//  FichierKitTests
//
//  Created for FichierKit Navigation.
//

import Testing
@testable import FichierKit

@Suite("NavigationRouter Tests")
@MainActor
struct NavigationRouterTests {
    private enum TestDestination: Hashable, Sendable {
        case folder(String)
    }

    @Test("Initial state starts at root")
    func initialStateIsRoot() {
        let router = NavigationRouter<TestDestination>()

        #expect(router.isAtRoot)
        #expect(!router.canGoBack)
        #expect(router.currentDestination == nil)
        #expect(router.depth == 0)
    }

    @Test("Push appends destination and avoids consecutive duplicate")
    func pushAppendsAndDeduplicatesConsecutive() {
        let router = NavigationRouter<TestDestination>()

        router.push(.folder("A"))
        router.push(.folder("A"))
        router.push(.folder("B"))

        #expect(router.path == [.folder("A"), .folder("B")])
        #expect(router.depth == 2)
        #expect(router.canGoBack)
        #expect(router.currentDestination == .folder("B"))
    }

    @Test("Pop removes topmost destination and returns nil at root")
    func popRemovesTopmost() {
        let router = NavigationRouter<TestDestination>(initialPath: [.folder("A"), .folder("B")])

        let popped = router.pop()
        #expect(popped == .folder("B"))
        #expect(router.path == [.folder("A")])

        let secondPop = router.pop()
        #expect(secondPop == .folder("A"))
        #expect(router.isAtRoot)

        let emptyPop = router.pop()
        #expect(emptyPop == nil)
    }

    @Test("Pop to specific destination truncates trailing path")
    func popToDestinationTruncates() {
        let router = NavigationRouter<TestDestination>(
            initialPath: [.folder("A"), .folder("B"), .folder("C")]
        )

        router.pop(to: .folder("A"))
        #expect(router.path == [.folder("A")])

        router.pop(to: .folder("Missing"))
        #expect(router.path == [.folder("A")])
    }

    @Test("Pop to root and replacePath update stack cleanly")
    func popToRootAndReplacePath() {
        let router = NavigationRouter<TestDestination>(
            initialPath: [.folder("A"), .folder("B")]
        )

        router.replacePath([.folder("X"), .folder("Y"), .folder("Z")])
        #expect(router.path == [.folder("X"), .folder("Y"), .folder("Z")])

        router.popToRoot()
        #expect(router.isAtRoot)
    }
}
