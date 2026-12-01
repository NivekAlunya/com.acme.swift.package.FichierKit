//
//  StreamMockSMBClient.swift
//  FichierKitTests
//

import Foundation
@testable import FichierKit

actor StreamMockSMBClient: SMBClientProtocol {
    private let reportedSize: Int64
    private let payload: Data
    private let truncateAt: Int?

    init(reportedSize: Int64, payload: Data, truncateAt: Int? = nil) {
        self.reportedSize = reportedSize
        self.payload = payload
        self.truncateAt = truncateAt
    }

    func listShares() async throws -> [String] { [] }
    func listDirectory(share: String, path: String) async throws -> [MediaSourceItem] { [] }
    func readFileData(share: String, path: String, maxBytes: Int64?) async throws -> Data { payload }
    func fileSize(share: String, path: String) async throws -> Int64 { reportedSize }
    func disconnect() async {}

    func readMediaRange(share: String, path: String, offset: Int64, length: Int) async throws -> Data {
        let effectiveEnd = truncateAt.map { min($0, payload.count) } ?? payload.count
        let start = Int(offset)
        guard start >= 0, start < effectiveEnd, length > 0 else {
            return Data()
        }
        let end = min(start + length, effectiveEnd)
        return payload.subdata(in: start..<end)
    }
}
