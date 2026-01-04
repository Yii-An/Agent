import Foundation

protocol QuotaServiceProtocol: Sendable {
    func fetchQuota(for account: Account) async throws -> QuotaSnapshot
}

enum QuotaError: Error, Sendable {
    case missingCredential(provider: ProviderType, hint: String? = nil)
    case unsupportedProvider(provider: ProviderType)
    case invalidResponse(reason: String)
    case rateLimited(retryAfterSeconds: Int? = nil)
    case networkError(underlying: Error)
}

extension QuotaError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .missingCredential(provider, hint):
            if let hint, !hint.isEmpty {
                return "Missing credential for \(provider.displayName). \(hint)"
            }
            return "Missing credential for \(provider.displayName)."
        case let .unsupportedProvider(provider):
            return "Unsupported provider: \(provider.displayName)."
        case let .invalidResponse(reason):
            return "Invalid response: \(reason)"
        case let .rateLimited(retryAfterSeconds):
            if let retryAfterSeconds {
                return "Rate limited. Retry after \(retryAfterSeconds)s."
            }
            return "Rate limited."
        case let .networkError(underlying):
            return "Network error: \(underlying.localizedDescription)"
        }
    }
}

struct ProviderCredential: Sendable {
    enum Kind: String, Sendable {
        case bearerToken
        case apiKey
    }

    let kind: Kind
    let value: String

    init(kind: Kind = .bearerToken, value: String) {
        self.kind = kind
        self.value = value
    }

    func authorizationHeader() -> (name: String, value: String) {
        switch kind {
        case .bearerToken:
            return ("Authorization", "Bearer \(value)")
        case .apiKey:
            return ("Authorization", value)
        }
    }
}

protocol CredentialResolving: Sendable {
    func resolveCredential(for account: Account) async throws -> ProviderCredential
}

struct CredentialResolver: CredentialResolving {
    // Direct key candidates (flat structure)
    private static let keyCandidates: [String] = [
        "api_key",
        "apikey",
        "apiKey",
        "token",
        "access_token",
        "accessToken",
        "auth_token",
        "authToken",
        "OPENAI_API_KEY",
        "ANTHROPIC_API_KEY"
    ]

    // Nested path candidates (dot-separated paths like "env.ANTHROPIC_AUTH_TOKEN")
    private static let nestedPathCandidates: [[String]] = [
        ["env", "ANTHROPIC_AUTH_TOKEN"],      // Claude Code: settings.json
        ["env", "ANTHROPIC_API_KEY"],
        ["tokens", "access_token"],            // Codex: auth.json
        ["tokens", "accessToken"]
    ]

    private static let filenameCandidates: [String] = [
        "settings.json",
        "auth.json",           // Codex OAuth
        "oauth_creds.json",    // Gemini OAuth
        "config.json",
        "credentials.json",
        "settings.toml",
        "config.toml",
        "credentials.toml"
    ]

    func resolveCredential(for account: Account) async throws -> ProviderCredential {
        let url = try await resolveConfigURL(for: account)
        let data = try await readFile(url: url)

        if let token = extractToken(from: data, fileURL: url) {
            return ProviderCredential(kind: .bearerToken, value: token)
        }

        throw QuotaError.missingCredential(
            provider: account.provider,
            hint: "No recognized token/apiKey field found in \(url.lastPathComponent)."
        )
    }

    private func resolveConfigURL(for account: Account) async throws -> URL {
        guard let sourcePath = account.sourcePath, !sourcePath.isEmpty else {
            throw QuotaError.missingCredential(provider: account.provider, hint: "Account.sourcePath is empty.")
        }

        let sourceURL = URL(fileURLWithPath: sourcePath).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw QuotaError.missingCredential(provider: account.provider, hint: "Config path does not exist.")
        }

        if isDir.boolValue {
            let fm = FileManager.default
            for name in Self.filenameCandidates {
                let candidate = sourceURL.appendingPathComponent(name)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            throw QuotaError.missingCredential(provider: account.provider, hint: "No known config file found in directory.")
        }

        return sourceURL
    }

    private func readFile(url: URL) async throws -> Data {
        do {
            return try await Task.detached(priority: .utility) {
                try Data(contentsOf: url, options: [.mappedIfSafe])
            }.value
        } catch {
            throw QuotaError.invalidResponse(reason: "Unable to read config file: \(error.localizedDescription)")
        }
    }

    private func extractToken(from data: Data, fileURL: URL) -> String? {
        let ext = fileURL.pathExtension.lowercased()
        if ext == "json" {
            return extractTokenFromJSON(data)
        }
        if ext == "toml" {
            return extractTokenFromTOML(data)
        }

        if let token = extractTokenFromJSON(data) { return token }
        return extractTokenFromTOML(data)
    }

    private func extractTokenFromJSON(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        guard let dict = obj as? [String: Any] else {
            return nil
        }

        // First try nested path candidates (highest priority for official CLI configs)
        for path in Self.nestedPathCandidates {
            if let token = extractNestedValue(from: dict, path: path) {
                return token
            }
        }

        // Then try direct key candidates at root level
        for candidate in Self.keyCandidates {
            if let token = stringToken(dict[candidate]) { return token }
        }

        // Finally do recursive search
        return findTokenRecursive(in: dict)
    }

    private func extractNestedValue(from dict: [String: Any], path: [String]) -> String? {
        guard !path.isEmpty else { return nil }

        var current: Any = dict
        for key in path {
            guard let currentDict = current as? [String: Any],
                  let next = currentDict[key] else {
                return nil
            }
            current = next
        }

        return stringToken(current)
    }

    private func findTokenRecursive(in value: Any) -> String? {
        if let dict = value as? [String: Any] {
            for candidate in Self.keyCandidates {
                if let token = stringToken(dict[candidate]) { return token }
                if let token = stringToken(dict[candidate.lowercased()]) { return token }
                if let token = stringToken(dict[candidate.uppercased()]) { return token }
            }

            for (_, v) in dict {
                if let token = findTokenRecursive(in: v) { return token }
            }
            return nil
        }

        if let array = value as? [Any] {
            for v in array {
                if let token = findTokenRecursive(in: v) { return token }
            }
            return nil
        }

        return nil
    }

    private func stringToken(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func extractTokenFromTOML(_ data: Data) -> String? {
        guard let text = decodeText(data) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { continue }
            if raw.hasPrefix("#") || raw.hasPrefix("//") { continue }
            guard let eq = raw.firstIndex(of: "=") else { continue }

            let keyPart = raw[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let valuePart = raw[raw.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)

            let normalizedKey = normalizeKey(String(keyPart))
            guard Self.keyCandidates.contains(where: { normalizeKey($0) == normalizedKey || normalizedKey.hasSuffix("." + normalizeKey($0)) }) else {
                continue
            }

            if let token = parseTomlValue(String(valuePart)) {
                return token
            }
        }
        return nil
    }

    private func decodeText(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .utf16LittleEndian) { return s }
        if let s = String(data: data, encoding: .utf16BigEndian) { return s }
        return nil
    }

    private func normalizeKey(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedQuotes = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return strippedQuotes.lowercased()
    }

    private func parseTomlValue(_ value: String) -> String? {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return nil }

        if v.hasPrefix("\"") || v.hasPrefix("'") {
            let quote = v.first!
            v.removeFirst()
            if let end = v.firstIndex(of: quote) {
                let token = String(v[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                return token.isEmpty ? nil : token
            }
            let token = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return token.isEmpty ? nil : token
        }

        if let hash = v.firstIndex(of: "#") {
            v = String(v[..<hash]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let slashes = v.range(of: "//") {
            v = String(v[..<slashes.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let token = v.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }
}

protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionHTTPClient: HTTPClient {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw QuotaError.invalidResponse(reason: "Non-HTTP URLResponse")
            }
            if http.statusCode == 429 {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
                throw QuotaError.rateLimited(retryAfterSeconds: retryAfter)
            }
            return (data, http)
        } catch let error as QuotaError {
            throw error
        } catch {
            throw QuotaError.networkError(underlying: error)
        }
    }
}

protocol ProviderQuotaClient: Sendable {
    var provider: ProviderType { get }
    func fetchQuota(
        for account: Account,
        credential: ProviderCredential,
        httpClient: HTTPClient
    ) async throws -> QuotaSnapshot
}

final class QuotaService: QuotaServiceProtocol, @unchecked Sendable {
    private let providerClients: [ProviderType: any ProviderQuotaClient]
    private let credentialResolver: CredentialResolving
    private let httpClient: HTTPClient

    init(
        providerClients: [ProviderType: any ProviderQuotaClient] = [:],
        credentialResolver: CredentialResolving = CredentialResolver(),
        httpClient: HTTPClient = URLSessionHTTPClient()
    ) {
        self.providerClients = providerClients
        self.credentialResolver = credentialResolver
        self.httpClient = httpClient
    }

    func fetchQuota(for account: Account) async throws -> QuotaSnapshot {
        guard let client = providerClients[account.provider] else {
            throw QuotaError.unsupportedProvider(provider: account.provider)
        }

        let credential = try await credentialResolver.resolveCredential(for: account)

        do {
            return try await client.fetchQuota(for: account, credential: credential, httpClient: httpClient)
        } catch let error as QuotaError {
            throw error
        } catch {
            throw QuotaError.networkError(underlying: error)
        }
    }
}

struct QuotaServiceStub: QuotaServiceProtocol {
    func fetchQuota(for account: Account) async throws -> QuotaSnapshot {
        return QuotaSnapshot(accountId: account.id, used: 0, limit: 0, updatedAt: Date(), resetAt: nil)
    }
}
