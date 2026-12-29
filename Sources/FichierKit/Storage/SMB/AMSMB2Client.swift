//
//  AMSMB2Client.swift
//  FichierKit
//
//

import Foundation
import AMSMB2
import Wappn

/// Actor-isolated SMB2/3 network client powered by `AMSMB2`, serializing all `libsmb2` operations safely.
public actor AMSMB2Client: SMBClientProtocol {
    public let server: SavedSMBConnection
    public let label: String
    private let password: String
    private let sessionFactory: @Sendable (SavedSMBConnection, String) throws -> any SMB2SessionProtocol
    private var manager: (any SMB2SessionProtocol)?
    var connectedShare: String?
    var directorySnapshot: AMSMB2DirectorySnapshot?
    private let operationLimiter = SMBVideoThumbnailLimiter(maxConcurrent: 1)

    public init(server: SavedSMBConnection, password: String, label: String = "shared") {
        self.server = server
        self.label = label
        self.password = password
        self.sessionFactory = Self.defaultSessionFactory
    }

    init(
        server: SavedSMBConnection,
        password: String,
        label: String = "shared",
        sessionFactory: @escaping @Sendable (SavedSMBConnection, String) throws -> any SMB2SessionProtocol
    ) {
        self.server = server
        self.label = label
        self.password = password
        self.sessionFactory = sessionFactory
    }

    /// Discovers non-hidden share volumes exported by the SMB server.
    public func listShares() async throws -> [String] {
        try await operationLimiter.withPermit {
            try await self.performListShares()
        }
    }

    /// Lists child folders and supported media files within the specified share and relative path.
    public func listDirectory(share: String, path: String) async throws -> [MediaSourceItem] {
        try await operationLimiter.withPermit {
            try await self.performListDirectory(share: share, path: path)
        }
    }

    /// Lists a bounded page of child folders and supported media files within the specified share and relative path.
    ///
    /// Because `AMSMB2.SMB2Manager.contentsOfDirectory(atPath:)` returns all directory entries in one snapshot and
    /// SMB2 lacks server-side sorting, the initial un-cursored fetch retrieves and classifies entries once,
    /// immediately drops raw filesystem dictionaries and unsupported extensions, caches one sorted directory index
    /// for subsequent cursored reads, and frees the index once exhausted, replaced, or disconnected.
    public func listDirectoryPage(
        share: String,
        path: String,
        request: SMBDirectoryPageRequest
    ) async throws -> SMBDirectoryPage {
        try await operationLimiter.withPermit {
            try await self.performListDirectoryPage(
                share: share,
                path: path,
                request: request
            )
        }
    }

    /// Reads complete file contents or a prefix up to `maxBytes` from the remote SMB share.
    public func readFileData(share: String, path: String, maxBytes: Int64?) async throws -> Data {
        #if DEBUG
        let queuedAt = ContinuousClock.now
        #endif
        return try await operationLimiter.withPermit {
            #if DEBUG
            let acquiredAt = ContinuousClock.now
            #endif
            let data = try await self.performReadFileData(share: share, path: path, maxBytes: maxBytes)
            #if DEBUG
            let waitMs = Self.elapsedMilliseconds(from: queuedAt, to: acquiredAt)
            let readMs = Self.elapsedMilliseconds(from: acquiredAt, to: .now)
            logi("[SMB:\(self.label)] readFileData \(FichierKitLog.redacted(path)) wait=\(waitMs)ms read=\(readMs)ms bytes=\(data.count)")
            #endif
            return data
        }
    }

    /// Reads a byte range with automatic reconnect recovery for progressive media streaming.
    public func readMediaRange(share: String, path: String, offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        #if DEBUG
        let queuedAt = ContinuousClock.now
        #endif
        return try await operationLimiter.withPermit {
            #if DEBUG
            let acquiredAt = ContinuousClock.now
            #endif
            let data = try await self.performReadMediaRange(share: share, path: path, offset: offset, length: length)
            #if DEBUG
            let waitMs = Self.elapsedMilliseconds(from: queuedAt, to: acquiredAt)
            let readMs = Self.elapsedMilliseconds(from: acquiredAt, to: .now)
            logi("[SMB:\(self.label)] readMediaRange off=\(offset) len=\(length) wait=\(waitMs)ms read=\(readMs)ms bytes=\(data.count)")
            #endif
            return data
        }
    }

    /// Queries the byte size of an item on the remote share.
    public func fileSize(share: String, path: String) async throws -> Int64 {
        try await operationLimiter.withPermit {
            try await self.performFileSize(share: share, path: path)
        }
    }

    /// Streams a remote SMB file directly to a local file URL.
    public func downloadFile(
        share: String,
        path: String,
        to localURL: URL,
        progress: (@Sendable (Int64, Int64) -> Bool)?
    ) async throws {
        try await operationLimiter.withPermit {
            try await self.performDownloadFile(share: share, path: path, to: localURL, progress: progress)
        }
    }

    /// Creates a new directory at the specified path within a share.
    public func createDirectory(share: String, path: String) async throws {
        try await operationLimiter.withPermit {
            try await self.performCreateDirectory(share: share, path: path)
        }
    }

    /// Removes an item (file or directory) at the specified path within a share.
    public func removeItem(share: String, path: String) async throws {
        try await operationLimiter.withPermit {
            try await self.performRemoveItem(share: share, path: path)
        }
    }

    /// Moves or renames an item (file or directory) within a share from `fromPath` to `toPath`.
    public func moveItem(share: String, fromPath: String, toPath: String) async throws {
        try await operationLimiter.withPermit {
            try await self.performMoveItem(share: share, fromPath: fromPath, toPath: toPath)
        }
    }

    /// Disconnects the underlying SMB session cleanly and clears any cached directory index.
    ///
    /// Safe to call from a cancelled task; permit acquisition and disconnect complete idempotently.
    public func disconnect() async {
        await Task {
            try? await self.operationLimiter.withPermit {
                await self.performDisconnect()
            }
        }.value
    }

    // MARK: - Serialized SMB Implementations

    /// Executes an async network operation with retries, connection reset handling, and backoff.
    private func withRetry<T>(
        maxAttempts: Int = 3,
        share: String? = nil,
        backoffMultiplier: Double = 1.0,
        onRetryableError: ((Error) -> Void)? = nil,
        operation: (Int, Bool) async throws -> T
    ) async throws -> T {
        var lastError: Error?

        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            do {
                let forceReconnect = attempt > 2 || (lastError.map(Self.isConnectionResetError) ?? false)
                return try await operation(attempt, forceReconnect)
            } catch is CancellationError {
                throw CancellationError()
            } catch let fileOp as FileOperationError {
                throw fileOp
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let posix = error as? POSIXError, posix.code == .ECANCELED {
                    throw CancellationError()
                }
                lastError = error
                onRetryableError?(error)

                if Self.isConnectionResetError(error) {
                    connectedShare = nil
                    await disconnectShareQuietly(manager, gracefully: false)
                    manager = nil
                }

                if !isSpinUpOrTransientError(error) {
                    connectedShare = nil
                    throw mapError(error, share: share)
                }

                if attempt < maxAttempts {
                    let backoff = Double(attempt) * backoffMultiplier
                    try await Task.sleep(for: .seconds(backoff))
                } else {
                    connectedShare = nil
                }
            }
        }

        throw mapError(lastError ?? SMBError.unreachable(server.host), share: share)
    }

    private func performListShares() async throws -> [String] {
        try await withRetry(maxAttempts: 3, share: nil, backoffMultiplier: 1.5) { _, _ in
            let mgr = try getOrCreateManager()
            let shareNames = try await mgr.listShareNames(enumerateHidden: false)
            connectedShare = nil
            return shareNames.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
        }
    }

    private func performListDirectory(share: String, path: String) async throws -> [MediaSourceItem] {
        try await fetchAndMapDirectoryEntries(share: share, normalizedPath: Self.normalizeRelativePath(path))
    }

    private func performListDirectoryPage(
        share: String,
        path: String,
        request: SMBDirectoryPageRequest
    ) async throws -> SMBDirectoryPage {
        try Task.checkCancellation()
        guard request.pageSize > 0 else {
            return SMBDirectoryPage(items: [], nextCursor: nil, totalCount: nil)
        }

        let normalizedPath = Self.normalizeRelativePath(path)
        let offset: Int
        if let cursor = request.cursor {
            guard let parsedOffset = Int(cursor), parsedOffset >= 0 else {
                return SMBDirectoryPage(items: [], nextCursor: nil, totalCount: nil)
            }
            offset = parsedOffset
        } else {
            offset = 0
            directorySnapshot = nil
        }

        let sortedItems: [MediaSourceItem]
        if let snapshot = directorySnapshot,
           request.cursor != nil,
           snapshot.share == share,
           snapshot.normalizedPath == normalizedPath,
           snapshot.sortKey == request.sortKey,
           snapshot.sortOrder == request.sortOrder {
            sortedItems = snapshot.items
        } else {
            directorySnapshot = nil
            let mapped = try await fetchAndMapDirectoryEntries(share: share, normalizedPath: normalizedPath)
            try Task.checkCancellation()
            sortedItems = MediaSourceItemSortComparator.sortFoldersFirst(
                mapped,
                sortBy: request.sortKey,
                order: request.sortOrder
            )
        }

        guard offset < sortedItems.count else {
            directorySnapshot = nil
            return SMBDirectoryPage(items: [], nextCursor: nil, totalCount: sortedItems.count)
        }

        let endIndex = min(offset + request.pageSize, sortedItems.count)
        let hasMore = endIndex < sortedItems.count
        if hasMore {
            directorySnapshot = AMSMB2DirectorySnapshot(
                share: share,
                normalizedPath: normalizedPath,
                sortKey: request.sortKey,
                sortOrder: request.sortOrder,
                items: sortedItems
            )
        } else {
            directorySnapshot = nil
        }

        return SMBDirectoryPage(
            items: Array(sortedItems[offset..<endIndex]),
            nextCursor: hasMore ? String(endIndex) : nil,
            totalCount: sortedItems.count
        )
    }

    private func fetchAndMapDirectoryEntries(share: String, normalizedPath: String) async throws -> [MediaSourceItem] {
        try await withRetry(
            maxAttempts: 4,
            share: share,
            backoffMultiplier: 1.5,
            onRetryableError: { [self] _ in
                directorySnapshot = nil
            },
            operation: { _, forceReconnect in
            let mgr = try await ensureConnected(to: share, forceReconnect: forceReconnect)
            try Task.checkCancellation()

            let entries = try await mgr.directoryEntries(atPath: normalizedPath)
            try Task.checkCancellation()

            let results = try entries.compactMap { entry -> MediaSourceItem? in
                if Task.isCancelled { throw CancellationError() }
                guard let name = entry.name,
                      !name.hasPrefix(".") else {
                    return nil
                }

                let entryPath = entry.path
                    ?? (normalizedPath.isEmpty ? name : "\(normalizedPath)/\(name)")
                let cleanRelativePath = Self.normalizeRelativePath(entryPath)
                let modifiedDate = entry.modifiedDate
                let fullPath = cleanRelativePath.isEmpty ? share : "\(share)/\(cleanRelativePath)"
                let itemID = "\(server.id)|\(share)::/\(cleanRelativePath)"

                if entry.isDirectory {
                    return MediaSourceItem(
                        id: itemID,
                        name: name,
                        path: fullPath,
                        type: .folder,
                        size: 0,
                        modifiedDate: modifiedDate,
                        sourceID: server.id,
                        smbShare: share,
                        smbPath: cleanRelativePath
                    )
                } else if entry.isRegularFile {
                    let ext = (name as NSString).pathExtension
                    guard let itemType = MediaItemType.from(extension: ext) else {
                        return nil
                    }
                    return MediaSourceItem(
                        id: itemID,
                        name: name,
                        path: fullPath,
                        type: itemType,
                        size: entry.fileSize,
                        modifiedDate: modifiedDate,
                        sourceID: server.id,
                        smbShare: share,
                        smbPath: cleanRelativePath
                    )
                }
                return nil
            }

            return results
        })
    }

    private func performReadFileData(share: String, path: String, maxBytes: Int64?) async throws -> Data {
        let normalizedPath = Self.normalizeRelativePath(path)
        return try await withRetry(maxAttempts: 4, share: share, backoffMultiplier: 1.5) { _, forceReconnect in
            let mgr = try await ensureConnected(to: share, forceReconnect: forceReconnect)
            let range: Range<Int64>? = (maxBytes.flatMap { $0 > 0 ? (0..<$0) : nil })
            return try await readContentsWithCancellation(manager: mgr, path: normalizedPath, range: range)
        }
    }

    private func performReadMediaRange(share: String, path: String, offset: Int64, length: Int) async throws -> Data {
        let normalizedPath = Self.normalizeRelativePath(path)
        return try await withRetry(maxAttempts: 3, share: share, backoffMultiplier: 1.0) { _, forceReconnect in
            let mgr = try await ensureConnected(to: share, forceReconnect: forceReconnect)
            let range: Range<Int64> = offset..<(offset + Int64(length))
            return try await readContentsWithCancellation(manager: mgr, path: normalizedPath, range: range)
        }
    }

    private func readContentsWithCancellation(
        manager mgr: any SMB2SessionProtocol,
        path: String,
        range: Range<Int64>?
    ) async throws -> Data {
        let cancellation = AtomicCancellationFlag()
        try Task.checkCancellation()
        do {
            let data = try await withTaskCancellationHandler {
                try await mgr.readContents(atPath: path, range: range) { _, _ in
                    // libsmb2 invokes progress outside any Swift Task context; read the lock-free flag.
                    !cancellation.isCancelled
                }
            } onCancel: {
                cancellation.cancel()
            }
            if cancellation.isCancelled {
                throw CancellationError()
            }
            return data
        } catch {
            if cancellation.isCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    private func performFileSize(share: String, path: String) async throws -> Int64 {
        let normalizedPath = Self.normalizeRelativePath(path)
        return try await withRetry(maxAttempts: 3, share: share, backoffMultiplier: 1.0) { _, forceReconnect in
            let mgr = try await ensureConnected(to: share, forceReconnect: forceReconnect)
            return try await mgr.fileSize(atPath: normalizedPath)
        }
    }

    private func performDownloadFile(
        share: String,
        path: String,
        to localURL: URL,
        progress: (@Sendable (Int64, Int64) -> Bool)?
    ) async throws {
        let normalizedPath = Self.normalizeRelativePath(path)
        let directoryURL = localURL.deletingLastPathComponent()

        // Each attempt downloads into a unique `.part` file next to the destination and is only moved
        // into place on success (`installCompletedFile`), so a failed or cancelled download can never
        // leave a truncated file that later looks like a valid cache entry.
        try await withRetry(maxAttempts: 2, share: share, backoffMultiplier: 1.0) { _, forceReconnect in
            let tempURL = directoryURL.appendingPathComponent(
                "\(localURL.lastPathComponent).\(UUID().uuidString).part"
            )
            let attempt = AMSMB2DownloadAttempt(
                share: share,
                normalizedPath: normalizedPath,
                tempURL: tempURL,
                destinationURL: localURL,
                forceReconnect: forceReconnect
            )
            try await performSingleDownloadAttempt(attempt, progress: progress)
        }
    }

    private func performSingleDownloadAttempt(
        _ attempt: AMSMB2DownloadAttempt,
        progress: (@Sendable (Int64, Int64) -> Bool)?
    ) async throws {
        var shouldCleanupTempFile = true
        defer {
            if shouldCleanupTempFile {
                try? FileManager.default.removeItem(at: attempt.tempURL)
            }
        }

        // libsmb2 invokes the progress closure on its own thread (no Swift Task context) and surfaces
        // an abort only as a generic error. This lock-free flag records cancellation from either `onCancel`
        // or the caller's progress closure so aborts map to `CancellationError` without retrying.
        let cancellation = AtomicCancellationFlag()
        let mgr = try await ensureConnected(to: attempt.share, forceReconnect: attempt.forceReconnect)
        try Task.checkCancellation()

        do {
            try await withTaskCancellationHandler {
                try await mgr.downloadItem(atPath: attempt.normalizedPath, to: attempt.tempURL) { bytes, total in
                    if cancellation.isCancelled {
                        return false
                    }
                    let shouldContinue = progress?(bytes, total) ?? true
                    if !shouldContinue {
                        cancellation.cancel()
                    }
                    return shouldContinue
                }
            } onCancel: {
                cancellation.cancel()
            }
        } catch {
            if Task.isCancelled || cancellation.isCancelled {
                throw CancellationError()
            }
            throw error
        }

        if Task.isCancelled || cancellation.isCancelled {
            throw CancellationError()
        }

        try Self.installCompletedFile(from: attempt.tempURL, to: attempt.destinationURL)
        shouldCleanupTempFile = false
    }

    private func performDisconnect() async {
        await disconnectShareQuietly(manager, gracefully: true)
        manager = nil
        connectedShare = nil
        directorySnapshot = nil
    }

    private func disconnectShareQuietly(_ session: (any SMB2SessionProtocol)?, gracefully: Bool) async {
        guard let session else { return }
        do {
            try await session.disconnectShare(gracefully: gracefully)
        } catch {
            logd("disconnectShare(gracefully: \(gracefully)) failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Private Helpers

    private func getOrCreateManager() throws -> any SMB2SessionProtocol {
        if let existing = manager {
            return existing
        }
        let created = try sessionFactory(server, password)
        self.manager = created
        return created
    }

    func ensureConnected(to share: String, forceReconnect: Bool = false) async throws -> any SMB2SessionProtocol {
        let mgr = try getOrCreateManager()
        if forceReconnect || connectedShare != share {
            #if DEBUG
            let start = ContinuousClock.now
            #endif
            if forceReconnect {
                await disconnectShareQuietly(mgr, gracefully: true)
                connectedShare = nil
            }
            try await mgr.connectShare(name: share)
            connectedShare = share
            #if DEBUG
            let ms = Self.elapsedMilliseconds(from: start, to: .now)
            logi("[SMB:\(label)] connectShare \(FichierKitLog.redacted(share)) force=\(forceReconnect) took=\(ms)ms")
            #endif
        }
        return mgr
    }

    #if DEBUG
    private nonisolated static func elapsedMilliseconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: end)
        return Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
    #endif

    private static let defaultSessionFactory: @Sendable (SavedSMBConnection, String) throws -> any SMB2SessionProtocol = { server, password in
        // Normalize user-entered hosts: strip whitespace and `smb://`, and drop an IPv6 zone id
        // (`%en0`), which libsmb2 cannot parse inside a URL.
        let cleanHost = server.host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "smb://", with: "")
            .components(separatedBy: "%").first ?? server.host

        guard let url = URL(string: "smb://\(cleanHost)") else {
            throw SMBError.unreachable(server.host)
        }

        let credential = URLCredential(
            user: server.username,
            password: password,
            persistence: .forSession
        )

        guard let created = SMB2Manager(url: url, credential: credential) else {
            throw SMBError.unreachable(server.host)
        }
        // Allow up to 60 seconds to accommodate idle/sleeping mechanical hard drives spinning up.
        created.timeout = 60.0
        return AMSMB2SessionAdapter(manager: created)
    }
}
