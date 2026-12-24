//
//  UIImage+MemoryCost.swift
//  FichierKit
//

#if canImport(UIKit)
import UIKit

extension UIImage {
    /// Estimated uncompressed RGBA bitmap size in bytes, accounting for display `scale` and animated frames.
    nonisolated public var estimatedDecodedByteCost: Int {
        let frameCount = max(1, images?.count ?? 1)
        let pixelWidth = Double(size.width) * Double(scale)
        let pixelHeight = Double(size.height) * Double(scale)
        let bytes = pixelWidth * pixelHeight * 4.0 * Double(frameCount)
        guard bytes.isFinite, bytes > 0 else { return 1 }
        return max(1, Int(min(bytes.rounded(.up), Double(Int.max / 2))))
    }
}
#endif
