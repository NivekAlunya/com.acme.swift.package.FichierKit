//
//  SMBClientProtocolDownloadTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("SMBClientProtocol Default Download Streaming Tests")
struct SMBClientProtocolDownloadTests {
    @Test("downloadFile streams known-size files and replaces existing destination")
    func testDownloadKnownSizeAndOverwrite() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let destination = tempDir.appendingPathComponent("video.bin")
        try Data("stale".utf8).write(to: destination)

        let expected = Data("hello-smb-stream".utf8)
        let client = StreamMockSMBClient(reportedSize: Int64(expected.count), payload: expected)
        try await client.downloadFile(share: "Media", path: "video.bin", to: destination, progress: nil)

        let actual = try Data(contentsOf: destination)
        #expect(actual == expected)
    }

    @Test("downloadFile throws on premature EOF when reported file size is positive")
    func testDownloadPrematureEOFThrows() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let destination = tempDir.appendingPathComponent("truncated.bin")
        let fullData = Data("abcdefghij".utf8)
        let client = StreamMockSMBClient(reportedSize: 10, payload: fullData, truncateAt: 4)

        await #expect(throws: SMBError.self) {
            try await client.downloadFile(share: "Media", path: "truncated.bin", to: destination, progress: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("downloadFile streams unknown-size files until empty chunk EOF")
    func testDownloadUnknownSizeStreamsUntilEOF() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let destination = tempDir.appendingPathComponent("unknown.bin")
        let expected = Data("unknown-length-payload".utf8)
        let client = StreamMockSMBClient(reportedSize: 0, payload: expected)

        try await client.downloadFile(share: "Media", path: "unknown.bin", to: destination, progress: nil)

        let actual = try Data(contentsOf: destination)
        #expect(actual == expected)
    }

    @Test("downloadFile aborts with CancellationError when progress returns false")
    func testDownloadProgressCancellation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let destination = tempDir.appendingPathComponent("cancelled.bin")
        let expected = Data("cancel-me".utf8)
        let client = StreamMockSMBClient(reportedSize: Int64(expected.count), payload: expected)

        await #expect(throws: CancellationError.self) {
            try await client.downloadFile(share: "Media", path: "cancelled.bin", to: destination) { _, _ in
                false
            }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
}
