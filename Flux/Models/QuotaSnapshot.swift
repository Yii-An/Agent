import Foundation

struct QuotaSnapshot: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let accountId: UUID
    var used: Int
    var limit: Int
    var updatedAt: Date
    var resetAt: Date?

    var remaining: Int { max(0, limit - used) }

    var usagePercent: Double {
        guard limit > 0 else { return 0 }
        return Double(used) / Double(limit)
    }

    init(
        id: UUID = UUID(),
        accountId: UUID,
        used: Int = 0,
        limit: Int = 0,
        updatedAt: Date = Date(),
        resetAt: Date? = nil
    ) {
        self.id = id
        self.accountId = accountId
        self.used = used
        self.limit = limit
        self.updatedAt = updatedAt
        self.resetAt = resetAt
    }
}
