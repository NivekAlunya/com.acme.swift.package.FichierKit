//
//  FlagRecorder.swift
//  FichierKitTests
//

/// Actor-isolated boolean flag for verifying callbacks in Swift 6 tests.
actor FlagRecorder {
    private(set) var wasCalled: Bool = false

    func mark() {
        wasCalled = true
    }
}
