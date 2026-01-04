import Foundation

enum ProviderType: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case gemini
    case opencode

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .opencode: return "OpenCode"
        }
    }
}
