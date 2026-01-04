import Foundation
import CryptoKit

protocol ConfigScanServiceProtocol: Sendable {
    func scanAccounts() async throws -> [Account]
}

struct ConfigScanServiceStub: ConfigScanServiceProtocol {
    func scanAccounts() async throws -> [Account] {
        return []
    }
}

struct ConfigScanService: ConfigScanServiceProtocol {
    private struct ProbePlan {
        let provider: ProviderType
        let rootName: String
        let candidates: [String]
    }

    private let probePlans: [ProbePlan] = [
        ProbePlan(provider: .claude, rootName: ".claude", candidates: ["settings.json", "config.json", "credentials.json"]),
        ProbePlan(provider: .codex, rootName: ".codex", candidates: ["config.json", "settings.json", "credentials.json"]),
        ProbePlan(provider: .gemini, rootName: ".gemini", candidates: ["settings.json", "config.json", "credentials.json"]),
        ProbePlan(provider: .opencode, rootName: ".opencode", candidates: ["config.json", "settings.json", "credentials.json"])
    ]

    func scanAccounts() async throws -> [Account] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var accounts: [Account] = []
        var seen: Set<String> = []

        for plan in probePlans {
            let rootURL = home.appendingPathComponent(plan.rootName)
            guard fm.fileExists(atPath: rootURL.path) else { continue }

            var foundCandidate = false
            for candidate in plan.candidates {
                let fileURL = rootURL.appendingPathComponent(candidate)
                if fm.fileExists(atPath: fileURL.path) {
                    let key = "\(plan.provider.rawValue)|\(fileURL.path)"
                    guard !seen.contains(key) else { continue }
                    seen.insert(key)

                    let account = Account(
                        id: stableUUID(for: key),
                        provider: plan.provider,
                        label: plan.provider.displayName,
                        sourcePath: fileURL.path,
                        isActive: true,
                        lastSeenAt: Date()
                    )
                    accounts.append(account)
                    foundCandidate = true
                    break
                }
            }

            if !foundCandidate {
                let key = "\(plan.provider.rawValue)|\(rootURL.path)"
                guard !seen.contains(key) else { continue }
                if let contents = try? fm.contentsOfDirectory(atPath: rootURL.path), !contents.isEmpty {
                    seen.insert(key)
                    let account = Account(
                        id: stableUUID(for: key),
                        provider: plan.provider,
                        label: "\(plan.provider.displayName) (dir)",
                        sourcePath: rootURL.path,
                        isActive: true,
                        lastSeenAt: Date()
                    )
                    accounts.append(account)
                }
            }
        }

        return accounts.sorted { $0.label < $1.label }
    }

    private func stableUUID(for key: String) -> UUID {
        let hash = SHA256.hash(data: Data(key.utf8))
        let bytes = Array(hash.prefix(16))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
