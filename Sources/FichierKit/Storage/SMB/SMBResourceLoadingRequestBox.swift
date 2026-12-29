//
//  SMBResourceLoadingRequestBox.swift
//  FichierKit
//

import AVFoundation
import Foundation

/// `@unchecked Sendable` identity wrapper holding an `AVAssetResourceLoadingRequest` (or test double) strongly
/// while queued or active so its pointer identity cannot be reused before cancellation is processed.
///
/// All AVFoundation property reads and mutations on `loadingRequest` must execute strictly on the owning
/// `AVAssetResourceLoader.delegateQueue`; `SMBResourceLoadingTaskTracker` only compares `object` via `===`.
final class SMBResourceLoadingRequestBox: @unchecked Sendable {
    let object: AnyObject

    init(_ object: AnyObject) {
        self.object = object
    }

    var loadingRequest: AVAssetResourceLoadingRequest? {
        object as? AVAssetResourceLoadingRequest
    }
}
