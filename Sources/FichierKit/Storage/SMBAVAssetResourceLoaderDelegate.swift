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
    public static let defaultChunkSize = 256 * 1024
    private static let boundedRangeChunkSize = 2 * 1024 * 1024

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
        chunkSize: Int = SMBAVAssetResourceLoaderDelegate.defaultChunkSize
    ) {
        self.client = client
        self.share = share
        self.path = path
        self.fileName = fileName
        self.fileSize = fileSize
        self.chunkSize = chunkSize > 0 ? chunkSize : Self.defaultChunkSize
        super.init()
    }

    deinit {
        taskTracker.enqueueCancelAll()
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
            delegateQueue: resourceLoader.delegateQueue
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

    // AVAssetResourceLoader requires all loadingRequest callbacks/mutations on its serial GCD delegateQueue.
    // swiftlint:disable no_legacy_dispatch_queue
    private func streamRange(
        startOffset: Int64,
        targetEnd: Int64,
        loadingRequest: AVAssetResourceLoadingRequest,
        delegateQueue: DispatchQueue?
    ) {
        let tracker = self.taskTracker
        let requestBox = SMBResourceLoadingRequestBox(loadingRequest)
        let reqLength = targetEnd - startOffset
        let toEnd = loadingRequest.dataRequest?.requestsAllDataToEndOfResource ?? false
        let effectiveChunkSize = toEnd ? chunkSize : max(chunkSize, Self.boundedRangeChunkSize)
        #if DEBUG
        let startedAt = ContinuousClock.now
        logi("[AVLoader] start off=\(startOffset) len=\(reqLength) toEnd=\(toEnd)")
        #endif

        // Read in `effectiveChunkSize` pieces (`256 KB` for unbounded probes that AVFoundation often cancels
        // after one chunk; at least `2 MB` for bounded `moov` reads to cut SMB round-trips ~8x) and dispatch
        // every `loadingRequest` / `dataRequest` access onto AVFoundation's serial `delegateQueue`.
        tracker.enqueueStart(
            request: requestBox,
            isCancelled: loadingRequest.isCancelled,
            onRejected: {
                await self.finishWithErrorIfNeeded(
                    requestBox,
                    on: delegateQueue,
                    error: CancellationError()
                )
            },
            operation: {
                do {
                    guard let result = try await self.readAndForwardChunks(
                        startOffset: startOffset,
                        targetEnd: targetEnd,
                        chunkSize: effectiveChunkSize,
                        requestBox: requestBox,
                        delegateQueue: delegateQueue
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

                    await self.finishLoadingRequest(
                        requestBox,
                        on: delegateQueue,
                        currentOffset: result.currentOffset,
                        targetEnd: targetEnd,
                        reachedPrematureEOF: result.reachedPrematureEOF
                    )
                } catch {
                    if !(error is CancellationError) {
                        logw("[AVLoader] error off=\(startOffset) len=\(reqLength): \(error.localizedDescription)")
                    }
                    await self.finishWithErrorIfNeeded(requestBox, on: delegateQueue, error: error)
                }
            }
        )
    }

    private func readAndForwardChunks(
        startOffset: Int64,
        targetEnd: Int64,
        chunkSize: Int,
        requestBox: SMBResourceLoadingRequestBox,
        delegateQueue: DispatchQueue?
    ) async throws -> (currentOffset: Int64, reachedPrematureEOF: Bool)? {
        var currentOffset = startOffset
        var reachedPrematureEOF = false

        while currentOffset < targetEnd {
            if await isRequestCancelled(requestBox, on: delegateQueue) {
                return nil
            }

            let bytesToRead = min(chunkSize, Int(targetEnd - currentOffset))
            let chunk = try await client.readMediaRange(
                share: share,
                path: path,
                offset: currentOffset,
                length: bytesToRead
            )

            if Task.isCancelled {
                await finishWithErrorIfNeeded(requestBox, on: delegateQueue, error: CancellationError())
                return nil
            }
            if chunk.isEmpty {
                reachedPrematureEOF = true
                break
            }

            let accepted = await runOnDelegateQueue(delegateQueue) {
                guard let request = requestBox.loadingRequest,
                      !request.isCancelled,
                      !request.isFinished,
                      let dataRequest = request.dataRequest else {
                    return false
                }
                dataRequest.respond(with: chunk)
                return true
            }
            if !accepted {
                return nil
            }
            currentOffset += Int64(chunk.count)
        }

        return (currentOffset, reachedPrematureEOF)
    }

    private func isRequestCancelled(
        _ requestBox: SMBResourceLoadingRequestBox,
        on queue: DispatchQueue?
    ) async -> Bool {
        let taskCancelled = Task.isCancelled
        let stillActive = await runOnDelegateQueue(queue) {
            guard let request = requestBox.loadingRequest else { return false }
            if taskCancelled || request.isCancelled {
                if !request.isCancelled && !request.isFinished {
                    request.finishLoading(with: CancellationError())
                }
                return false
            }
            return !request.isFinished
        }
        return !stillActive
    }

    private func finishWithErrorIfNeeded(
        _ requestBox: SMBResourceLoadingRequestBox,
        on queue: DispatchQueue?,
        error: any Error
    ) async {
        _ = await runOnDelegateQueue(queue) {
            guard let request = requestBox.loadingRequest,
                  !request.isCancelled,
                  !request.isFinished else {
                return false
            }
            request.finishLoading(with: error)
            return true
        }
    }

    private func finishLoadingRequest(
        _ requestBox: SMBResourceLoadingRequestBox,
        on queue: DispatchQueue?,
        currentOffset: Int64,
        targetEnd: Int64,
        reachedPrematureEOF: Bool
    ) async {
        let taskCancelled = Task.isCancelled
        _ = await runOnDelegateQueue(queue) {
            guard let request = requestBox.loadingRequest,
                  !request.isCancelled,
                  !request.isFinished else {
                return false
            }
            if taskCancelled {
                request.finishLoading(with: CancellationError())
            } else if currentOffset >= targetEnd {
                request.finishLoading()
            } else if reachedPrematureEOF {
                request.finishLoading(with: NSError(
                    domain: "SMBAVAssetResourceLoaderDelegate",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Unexpected EOF at offset \(currentOffset) of \(targetEnd)."]
                ))
            } else {
                request.finishLoading(with: NSError(
                    domain: "SMBAVAssetResourceLoaderDelegate",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "Incomplete byte range read."]
                ))
            }
            return true
        }
    }

    private func runOnDelegateQueue(
        _ queue: DispatchQueue?,
        _ work: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard let queue else {
            return work()
        }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }
    // swiftlint:enable no_legacy_dispatch_queue

    /// Called when AVFoundation abandons a request (seek, teardown). Cancels the matching SMB read task.
    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        taskTracker.enqueueCancel(request: SMBResourceLoadingRequestBox(loadingRequest))
    }

    public nonisolated func cancelAll() {
        taskTracker.enqueueCancelAll()
    }
}
