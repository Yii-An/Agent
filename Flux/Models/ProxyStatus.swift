import Foundation

struct ProxyStatus: Codable, Hashable, Sendable {
    var isRunning: Bool
    var activeProvider: String?
    var availableProviders: [String]
    var lastCheckedAt: Date

    init(
        isRunning: Bool,
        activeProvider: String?,
        availableProviders: [String],
        lastCheckedAt: Date = Date()
    ) {
        self.isRunning = isRunning
        self.activeProvider = activeProvider
        self.availableProviders = availableProviders
        self.lastCheckedAt = lastCheckedAt
    }
}

