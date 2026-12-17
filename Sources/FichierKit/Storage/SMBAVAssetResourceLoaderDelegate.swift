//
//  SMBAVAssetResourceLoaderDelegate.swift
//  FichierKit
//
//

import Foundation
import AVFoundation
import UniformTypeIdentifiers
import Wappn

/// `AVAssetResourceLoaderDelegate` streaming native video byte ranges on demand from an `SMBClientProtocol`
/// over the custom `smbstream://` URL scheme without local HTTP loopback sockets or disk buffering.
///
/// AVFoundation hands unknown-scheme URLs to this delegate as `AVAssetResourceLoadingRequest`s: first a
/// content-information request (type, length, range support), then one or more data requests for byte
/// ranges. Each request is served by a tracked `Task` so AVFoundation cancellations stop the SMB reads.
/// The delegate must be installed with a serial GCD queue (an AVFoundation API requirement).
public nonisolated final class SMBAVAssetResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    public static let scheme = "smbstream"

    private let client: any SMBClientProtocol
    private let share: String
    private let path: String
    private let fileName: String
    private let fileSize: Int64
    private let chunkSize: Int
    private let taskTracker = SMBResourceLoadingTaskTracker()

    public init(
        client: any SMBClientProtocol,
        share: String,
        path: String,
        fileName: String,
        fileSize: Int64,
        chunkSize: Int = 256 * 1024
    ) {
        self.client = client
        self.share = share
        self.path = path
        self.fileName = fileName
        self.fileSize = fileSize
        self.chunkSize = chunkSize
        super.init()
    }

    /// Builds a unique `smbstream://` URL. The random name avoids AVFoundation reusing cached
    /// resources between files; the real extension is kept so AVFoundation can infer the container.
    public static func makeStreamURL(fileName: String) -> URL {
        let ext = (fileName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        return URL(string: "\(scheme)://stream/\(UUID().uuidString).\(safeExt)") ?? URL(fileURLWithPath: "/")
    }

    /// Returns a recommended `AVPlayerItem.preferredForwardBufferDuration` in seconds scaled to file size.
    public static func recommendedForwardBufferDuration(forFileSize bytes: Int64) -> TimeInterval {
        let oneGiB: Int64 = 1024 * 1024 * 1024
        if bytes >= 10 * oneGiB {
            return 5.0
        }
        if bytes >= 4 * oneGiB {
            return 4.0
        }
        if bytes >= oneGiB {
            return 3.0
        }
        return 2.0
    }

    /// Returns a recommended SMB read `chunkSize` in bytes scaled to file size.
    public static func recommendedChunkSize(forFileSize bytes: Int64) -> Int {
        let fourGiB: Int64 = 4 * 1024 * 1024 * 1024
        return bytes >= fourGiB ? 4 * 1024 * 1024 : 2 * 1024 * 1024
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard fileSize > 0 else {
            loadingRequest.finishLoading(with: NSError(
                domain: "SMBAVAssetResourceLoaderDelegate",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Unknown SMB video file size."]
            ))
            return true
        }

        configureContentInformation(for: loadingRequest)

        guard let dataRequest = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }

        guard let range = computeByteRange(for: dataRequest) else {
            loadingRequest.finishLoading()
            return true
        }

        streamRange(
            startOffset: range.startOffset,
            targetEnd: range.targetEnd,
            loadingRequest: loadingRequest,
            dataRequest: dataRequest
        )
        return true
    }

    private func configureContentInformation(for loadingRequest: AVAssetResourceLoadingRequest) {
        // Answer the content-information request: AVFoundation needs length and byte-range support
        // before it will issue data requests.
        guard let info = loadingRequest.contentInformationRequest else { return }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if let utType = UTType(filenameExtension: ext) {
            info.contentType = utType.identifier
        } else if ext == "mov" {
            info.contentType = "com.apple.quicktime-movie"
        } else {
            info.contentType = "public.mpeg-4"
        }
        info.contentLength = fileSize
        info.isByteRangeAccessSupported = true
    }

    private func computeByteRange(for dataRequest: AVAssetResourceLoadingDataRequest) -> (startOffset: Int64, targetEnd: Int64)? {
        // `currentOffset` (not `requestedOffset`) so a request partially fulfilled earlier resumes
        // where it stopped. `requestsAllDataToEndOfResource` means "length is unbounded".
        let startOffset = dataRequest.currentOffset
        let remaining = max(0, fileSize - startOffset)
        let requestedCount = dataRequest.requestsAllDataToEndOfResource
            ? remaining
            : Int64(dataRequest.requestedLength)
        let safeLength = Int(min(max(0, requestedCount), remaining, Int64(Int.max)))
        guard safeLength > 0 else { return nil }
        return (startOffset, startOffset + Int64(safeLength))
    }

    private func streamRange(
        startOffset: Int64,
        targetEnd: Int64,
        loadingRequest: AVAssetResourceLoadingRequest,
        dataRequest: AVAssetResourceLoadingDataRequest
    ) {
        let tracker = self.taskTracker
        // Identify the request by object identity so `didCancel` can find and cancel the matching task.
        let requestID = ObjectIdentifier(loadingRequest)
        let reqLength = targetEnd - startOffset
        #if DEBUG
        let startedAt = ContinuousClock.now
        let toEnd = dataRequest.requestsAllDataToEndOfResource
        logi("[AVLoader] start off=\(startOffset) len=\(reqLength) toEnd=\(toEnd)")
        #endif

        // Read in `chunkSize` pieces and feed each to `respond(with:)` so playback can start before
        // the full range is read. The loop re-checks cancellation after every await; finishing a
        // request that AVFoundation already cancelled or finished would raise an exception.
        Task {
            let started = await tracker.runTask(for: requestID, isCancelled: loadingRequest.isCancelled) {
                do {
                    guard let result = try await self.readAndForwardChunks(
                        startOffset: startOffset,
                        targetEnd: targetEnd,
                        loadingRequest: loadingRequest,
                        dataRequest: dataRequest
                    ) else {
                        #if DEBUG
                        let d = startedAt.duration(to: .now)
                        let ms = Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
                        logi("[AVLoader] cancelled off=\(startOffset) len=\(reqLength) after=\(ms)ms")
                        #endif
                        return
                    }

                    #if DEBUG
                    let d = startedAt.duration(to: .now)
                    let ms = Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
                    logi("[AVLoader] done off=\(startOffset) read=\(result.currentOffset - startOffset) eof=\(result.reachedPrematureEOF) in \(ms)ms")
                    #endif

                    self.finishLoadingRequest(
                        loadingRequest,
                        currentOffset: result.currentOffset,
                        targetEnd: targetEnd,
                        reachedPrematureEOF: result.reachedPrematureEOF
                    )
                } catch {
                    if !(error is CancellationError) {
                        logw("[AVLoader] error off=\(startOffset) len=\(reqLength): \(error.localizedDescription)")
                    }
                    if !loadingRequest.isCancelled && !loadingRequest.isFinished {
                        loadingRequest.finishLoading(with: error)
                    }
                }
            }
            if !started && !loadingRequest.isCancelled && !loadingRequest.isFinished {
                loadingRequest.finishLoading(with: CancellationError())
            }
        }
    }

    private func readAndForwardChunks(
        startOffset: Int64,
        targetEnd: Int64,
        loadingRequest: AVAssetResourceLoadingRequest,
        dataRequest: AVAssetResourceLoadingDataRequest
    ) async throws -> (currentOffset: Int64, reachedPrematureEOF: Bool)? {
        var currentOffset = startOffset
        var reachedPrematureEOF = false

        while currentOffset < targetEnd {
            if isRequestCancelled(loadingRequest) {
                return nil
            }

            let bytesToRead = min(chunkSize, Int(targetEnd - currentOffset))
            let chunk = try await client.readMediaRange(
                share: share,
                path: path,
                offset: currentOffset,
                length: bytesToRead
            )

            if isRequestCancelled(loadingRequest) {
                return nil
            }
            if chunk.isEmpty {
                reachedPrematureEOF = true
                break
            }

            dataRequest.respond(with: chunk)
            currentOffset += Int64(chunk.count)
        }

        return (currentOffset, reachedPrematureEOF)
    }

    private func isRequestCancelled(_ loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard Task.isCancelled || loadingRequest.isCancelled else { return false }
        if !loadingRequest.isCancelled && !loadingRequest.isFinished {
            loadingRequest.finishLoading(with: CancellationError())
        }
        return true
    }

    private func finishLoadingRequest(
        _ loadingRequest: AVAssetResourceLoadingRequest,
        currentOffset: Int64,
        targetEnd: Int64,
        reachedPrematureEOF: Bool
    ) {
        guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
        if Task.isCancelled {
            loadingRequest.finishLoading(with: CancellationError())
        } else if currentOffset >= targetEnd {
            loadingRequest.finishLoading()
        } else if reachedPrematureEOF {
            loadingRequest.finishLoading(with: NSError(
                domain: "SMBAVAssetResourceLoaderDelegate",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Unexpected EOF at offset \(currentOffset) of \(targetEnd)."]
            ))
        } else {
            loadingRequest.finishLoading(with: NSError(
                domain: "SMBAVAssetResourceLoaderDelegate",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "Incomplete byte range read."]
            ))
        }
    }

    /// Called when AVFoundation abandons a request (seek, teardown). Cancels the matching SMB read task.
    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let requestID = ObjectIdentifier(loadingRequest)
        Task { [taskTracker] in
            await taskTracker.cancelTask(for: requestID)
        }
    }

    public nonisolated func cancelAll() {
        Task { [taskTracker] in
            await taskTracker.cancelAll()
        }
    }
}
