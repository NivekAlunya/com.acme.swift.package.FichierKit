//
//  AMSMB2ClientErrorMappingTests.swift
//  FichierKitTests
//

import Foundation
import Testing
@testable import FichierKit

@Suite("AMSMB2Client Error Mapping & Path Validation Tests")
struct AMSMB2ClientErrorMappingTests {
    private let testServer = SavedSMBConnection(
        host: "192.168.1.100",
        username: "user",
        lastConnected: Date()
    )

    @Test("isConnectionResetError detects POSIX reset codes and SMB status messages")
    func testIsConnectionResetError() {
        #expect(AMSMB2Client.isConnectionResetError(POSIXError(.ECONNRESET)))
        #expect(AMSMB2Client.isConnectionResetError(POSIXError(.EPIPE)))
        #expect(AMSMB2Client.isConnectionResetError(POSIXError(.ENOTCONN)))
        #expect(!AMSMB2Client.isConnectionResetError(POSIXError(.ENOENT)))

        let resetMsg = NSError(domain: "SMB", code: 1, userInfo: [NSLocalizedDescriptionKey: "STATUS_CONNECTION_RESET"])
        let hexMsg = NSError(domain: "SMB", code: 2, userInfo: [NSLocalizedDescriptionKey: "Error 0xc000020d"])
        let normalMsg = NSError(domain: "SMB", code: 3, userInfo: [NSLocalizedDescriptionKey: "Permission denied"])
        #expect(AMSMB2Client.isConnectionResetError(resetMsg))
        #expect(AMSMB2Client.isConnectionResetError(hexMsg))
        #expect(!AMSMB2Client.isConnectionResetError(normalMsg))
    }

    @Test("isSpinUpOrTransientError classifies transient, spin-up, and fatal errors")
    func testIsSpinUpOrTransientError() async {
        let client = AMSMB2Client(server: testServer, password: "pwd") { _, _ in MockSMB2Session() }

        #expect(await !client.isSpinUpOrTransientError(CancellationError()))
        #expect(await client.isSpinUpOrTransientError(SMBError.timeout))
        #expect(await client.isSpinUpOrTransientError(SMBError.unreachable("192.168.1.100")))
        #expect(await !client.isSpinUpOrTransientError(SMBError.badCredentials))
        #expect(await !client.isSpinUpOrTransientError(SMBError.shareNotFound("Media")))

        #expect(await client.isSpinUpOrTransientError(POSIXError(.ETIMEDOUT)))
        #expect(await client.isSpinUpOrTransientError(POSIXError(.EBUSY)))
        #expect(await !client.isSpinUpOrTransientError(POSIXError(.EACCES)))
        #expect(await !client.isSpinUpOrTransientError(POSIXError(.ENOENT)))

        let spinUp = NSError(domain: "SMB", code: 1, userInfo: [NSLocalizedDescriptionKey: "STATUS_DEVICE_NOT_READY"])
        let ioTimeout = NSError(domain: "SMB", code: 2, userInfo: [NSLocalizedDescriptionKey: "0xc00000b5 timeout"])
        #expect(await client.isSpinUpOrTransientError(spinUp))
        #expect(await client.isSpinUpOrTransientError(ioTimeout))
    }

    @Test("mapError maps POSIX codes and message heuristics to SMBError")
    func testMapError() async {
        let client = AMSMB2Client(server: testServer, password: "pwd") { _, _ in MockSMB2Session() }

        #expect(await client.mapError(POSIXError(.EACCES), share: "Media") == .badCredentials)
        #expect(await client.mapError(POSIXError(.ETIMEDOUT), share: "Media") == .timeout)
        #expect(await client.mapError(POSIXError(.ECONNREFUSED), share: "Media") == .unreachable("192.168.1.100"))
        #expect(await client.mapError(POSIXError(.ENOENT), share: "Media") == .shareNotFound("Media"))

        let authErr = NSError(domain: "SMB", code: 1, userInfo: [NSLocalizedDescriptionKey: "Authentication failed"])
        let timeoutErr = NSError(domain: "SMB", code: 2, userInfo: [NSLocalizedDescriptionKey: "Request timed out"])
        let connectErr = NSError(domain: "SMB", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not connect to host"])
        #expect(await client.mapError(authErr, share: nil) == .badCredentials)
        #expect(await client.mapError(timeoutErr, share: nil) == .timeout)
        #expect(await client.mapError(connectErr, share: nil) == .unreachable("192.168.1.100"))
    }

    @Test("validatePathComponents rejects traversal, colons, backslashes, empty, and dot segments")
    func testValidatePathComponents() throws {
        try AMSMB2Client.validatePathComponents("Photos/2026/Vacation")

        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder/../Secret")
        }
        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder/./File")
        }
        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder/bad:name")
        }
        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder\\..\\Secret")
        }
        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder//File")
        }
        #expect(throws: FileOperationError.self) {
            try AMSMB2Client.validatePathComponents("Folder/   /File")
        }
        #expect(AMSMB2Client.normalizeRelativePath("/Photos/2026/") == "Photos/2026")
        #expect(AMSMB2Client.normalizeRelativePath(".") == "")
    }
}
