//
//  AnimatedImageDecoderTests.swift
//  FichierKitTests
//

#if canImport(UIKit)
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import FichierKit

@Suite("AnimatedImageDecoder Tests")
struct AnimatedImageDecoderTests {

    private func makeAnimatedGIF(size: CGSize, frameCount: Int, frameDelay: Double) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frameCount, nil)
        )
        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(destination, fileProps as CFDictionary)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: frameDelay]
        ]
        for index in 0..<frameCount {
            let color: UIColor = index.isMultiple(of: 2) ? .systemBlue : .systemGreen
            let frame = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                color.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            if let cgImage = frame.cgImage {
                CGImageDestinationAddImage(destination, cgImage, frameProps as CFDictionary)
            }
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test("Corrupt data returns nil or fallback")
    func testCorruptDataFallback() {
        let corruptData = Data([0xDE, 0xAD, 0xBE, 0xEF])
        let image = AnimatedImageDecoder.decode(from: corruptData)
        #expect(image == nil)
    }

    @Test("Empty data returns nil")
    func testEmptyData() {
        let emptyData = Data()
        let image = AnimatedImageDecoder.decode(from: emptyData)
        #expect(image == nil)
    }

    @Test("Valid animated GIF decodes into animated image with frames")
    func testValidAnimatedGIF() {
        // Minimal 2-frame 1x1 GIF89a with 100ms and 200ms delays
        let gifBytes: [UInt8] = [
            71, 73, 70, 56, 57, 97, 1, 0, 1, 0, 128, 0, 0, 0, 0, 0,
            255, 255, 255, 33, 249, 4, 0, 10, 0, 0, 0, 44, 0, 0, 0, 0,
            1, 0, 1, 0, 0, 2, 2, 68, 1, 0, 33, 249, 4, 0, 20, 0,
            0, 0, 44, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 68, 1,
            0, 59
        ]
        let gifData = Data(gifBytes)
        let image = AnimatedImageDecoder.decode(from: gifData)

        #expect(image != nil)
        if let image {
            #expect(image.images?.count == 2)
            #expect(image.duration >= 0.29 && image.duration <= 0.31)
        }
    }

    @Test("Single-frame image is downsampled to maxPixelSize")
    func singleFrameRespectsMaxPixelSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pngData = try #require(
            UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { ctx in
                UIColor.systemRed.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            }.pngData()
        )
        let decoded = try #require(AnimatedImageDecoder.decode(from: pngData, maxPixelSize: 100))
        #expect(max(decoded.size.width * decoded.scale, decoded.size.height * decoded.scale) <= 100)
    }

    @Test("Animated GIF respects maxFrames and preserves total duration")
    func animatedGIFRespectsMaxFramesAndDuration() throws {
        let gifData = try makeAnimatedGIF(size: CGSize(width: 32, height: 32), frameCount: 6, frameDelay: 0.1)
        let decoded = try #require(AnimatedImageDecoder.decode(from: gifData, maxPixelSize: 64, maxFrames: 3))
        #expect(decoded.images?.count == 3)
        #expect(decoded.duration >= 0.58 && decoded.duration <= 0.62)
    }

    @Test("Animated GIF shrinks frame dimensions to stay within byte budget")
    func animatedGIFRespectsByteBudget() throws {
        let gifData = try makeAnimatedGIF(size: CGSize(width: 200, height: 200), frameCount: 4, frameDelay: 0.1)
        let budget = 50 * 50 * 4 * 4
        let decoded = try #require(
            AnimatedImageDecoder.decode(
                from: gifData,
                maxPixelSize: 200,
                maxFrames: 4,
                maxTotalDecodedBytes: budget
            )
        )
        #expect(decoded.images?.count == 4)
        #expect(decoded.estimatedDecodedByteCost <= budget)
    }

    @Test("Non-positive pixel, frame, or byte limits return nil")
    func nonPositiveLimitsReturnNil() throws {
        let gifData = try makeAnimatedGIF(size: CGSize(width: 8, height: 8), frameCount: 2, frameDelay: 0.1)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxPixelSize: 0) == nil)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxPixelSize: -1) == nil)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxFrames: 0) == nil)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxFrames: -2) == nil)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxTotalDecodedBytes: 0) == nil)
        #expect(AnimatedImageDecoder.decode(from: gifData, maxTotalDecodedBytes: -1024) == nil)
    }

    @Test("SMBImageLoader.decodeDownsampledImage returns nil on corrupt or empty data")
    func decodeDownsampledImageRejectsInvalidData() {
        #expect(SMBImageLoader.decodeDownsampledImage(from: Data([0xDE, 0xAD, 0xBE, 0xEF]), maxPixelSize: 128) == nil)
        #expect(SMBImageLoader.decodeDownsampledImage(from: Data(), maxPixelSize: 128) == nil)
    }
}
#endif
