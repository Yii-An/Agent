import Foundation

enum AppMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case monitor
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monitor: return "Monitor"
        case .full: return "Full"
        }
    }

    var subtitle: String {
        switch self {
        case .monitor: return "仅配额监控"
        case .full: return "配额 + 代理 + 故障转移"
        }
    }
}
