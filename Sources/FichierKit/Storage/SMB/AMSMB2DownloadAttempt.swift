import Foundation

struct AMSMB2DownloadAttempt: Sendable {
    let share: String
    let normalizedPath: String
    let tempURL: URL
    let destinationURL: URL
    let forceReconnect: Bool
}
