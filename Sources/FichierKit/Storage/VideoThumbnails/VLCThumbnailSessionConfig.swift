import CoreGraphics

struct VLCThumbnailSessionConfig: Sendable {
    let maxDimension: CGFloat
    let snapshotPosition: Float
    let timeoutSeconds: Double
    let snapshotTimeSeconds: Double?
    let options: VLCPlaybackOptions?
    let onDurationResolved: (@Sendable (Double) -> Void)?
}
