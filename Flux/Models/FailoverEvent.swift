import Foundation

struct FailoverEvent: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let fromProvider: String?
    let toProvider: String?
    let reason: String
    let success: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        fromProvider: String?,
        toProvider: String?,
        reason: String,
        success: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.fromProvider = fromProvider
        self.toProvider = toProvider
        self.reason = reason
        self.success = success
    }
}

