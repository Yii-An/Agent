import Foundation

struct Account: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var provider: ProviderType
    var label: String
    var sourcePath: String?
    var isActive: Bool
    var lastSeenAt: Date?

    init(
        id: UUID = UUID(),
        provider: ProviderType,
        label: String,
        sourcePath: String? = nil,
        isActive: Bool = true,
        lastSeenAt: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.label = label
        self.sourcePath = sourcePath
        self.isActive = isActive
        self.lastSeenAt = lastSeenAt
    }
}
