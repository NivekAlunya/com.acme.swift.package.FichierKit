//
//  UIImageMemoryCostTests.swift
//  FichierKitTests
//

import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import FichierKit

@Suite("UIImage Memory Cost & Cache Limits Tests")
struct UIImageMemoryCostTests {
    #if canImport(UIKit)
    @Test("ThreadSafeMemoryCache exposes configured countLimit and totalCostLimit")
    func threadSafeMemoryCacheExposesLimits() {
        let cache = ThreadSafeMemoryCache<NSString, UIImage>(countLimit: 42, totalCostLimit: 1024)
        #expect(cache.countLimit == 42)
        #expect(cache.totalCostLimit == 1024)
    }

    private func makeImage(size: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    @Test("estimatedDecodedByteCost accounts for image scale")
    func costAccountsForScale() {
        let img1x = makeImage(size: CGSize(width: 10, height: 20), scale: 1.0)
        let img2x = makeImage(size: CGSize(width: 10, height: 20), scale: 2.0)
        let img3x = makeImage(size: CGSize(width: 10, height: 20), scale: 3.0)

        #expect(img1x.estimatedDecodedByteCost == 10 * 20 * 4)
        #expect(img2x.estimatedDecodedByteCost == 20 * 40 * 4)
        #expect(img3x.estimatedDecodedByteCost == 30 * 60 * 4)
    }

    @Test("estimatedDecodedByteCost accounts for animated frame count")
    func costAccountsForAnimatedFrames() throws {
        let frame = makeImage(size: CGSize(width: 10, height: 10), scale: 2.0)
        let animated = try #require(UIImage.animatedImage(with: [frame, frame, frame], duration: 0.3))
        #expect(animated.estimatedDecodedByteCost == 20 * 20 * 4 * 3)
    }

    @Test("estimatedDecodedByteCost clamps empty UIImage to at least 1 byte")
    func costClampsEmptyImage() {
        let empty = UIImage()
        #expect(empty.estimatedDecodedByteCost == 1)
    }
    #endif
}
