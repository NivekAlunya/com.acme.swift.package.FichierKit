//
//  SMBWeakRequestRef.swift
//  FichierKit
//

import Foundation

/// Weak reference wrapper used for out-of-order cancellation notices so deallocated requests
/// cannot collide with newly allocated objects or retain abandoned requests indefinitely.
final class SMBWeakRequestRef: @unchecked Sendable {
    weak var object: AnyObject?

    init(_ object: AnyObject) {
        self.object = object
    }
}
