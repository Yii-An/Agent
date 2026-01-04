import Foundation

struct ClaudeQuotaClient: ProviderQuotaClient {
    let provider: ProviderType = .claude

    private static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let oauthBetaHeader = "oauth-2025-04-20"

    func fetchQuota(
        for account: Account,
        credential: ProviderCredential,
        httpClient: HTTPClient
    ) async throws -> QuotaSnapshot {
        guard account.provider == .claude else {
            throw QuotaError.unsupportedProvider(provider: account.provider)
        }

        guard credential.kind == .bearerToken else {
            throw QuotaError.missingCredential(
                provider: .claude,
                hint: "Anthropic OAuth access token required for usage endpoint."
            )
        }

        var request = URLRequest(url: Self.usageURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(credential.value)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.oauthBetaHeader, forHTTPHeaderField: "anthropic-beta")

        let (data, response) = try await httpClient.data(for: request)

        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 429 {
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
                throw QuotaError.rateLimited(retryAfterSeconds: retryAfter)
            }
            throw QuotaError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        let payload: OAuthUsageResponse
        do {
            payload = try decoder.decode(OAuthUsageResponse.self, from: data)
        } catch {
            throw QuotaError.invalidResponse(reason: "Failed to decode Anthropic OAuth usage response.")
        }

        if payload.type == "error" {
            let message = payload.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw QuotaError.invalidResponse(reason: message?.isEmpty == false ? message! : "Anthropic OAuth usage API error.")
        }

        guard let window = payload.fiveHour ?? payload.sevenDay else {
            throw QuotaError.invalidResponse(reason: "Usage response missing five_hour/seven_day fields.")
        }

        guard let mapped = Self.map(window: window) else {
            throw QuotaError.invalidResponse(reason: "Usage window missing utilization or used/limit.")
        }

        return QuotaSnapshot(
            accountId: account.id,
            used: mapped.used,
            limit: mapped.limit,
            updatedAt: Date(),
            resetAt: mapped.resetAt
        )
    }
}

private extension ClaudeQuotaClient {
    struct OAuthUsageResponse: Decodable {
        let type: String?
        let error: APIError?

        let fiveHour: UsageWindow?
        let sevenDay: UsageWindow?
        let sevenDaySonnet: UsageWindow?
        let sevenDayOpus: UsageWindow?
        let extraUsage: ExtraUsage?
    }

    struct APIError: Decodable {
        let type: String?
        let message: String?
    }

    struct UsageWindow: Decodable {
        let utilization: Double?
        let used: Double?
        let limit: Double?
        let resetsAt: String?
    }

    struct ExtraUsage: Decodable {
        let isEnabled: Bool?
        let monthlyLimit: Double?
        let usedCredits: Double?
        let utilization: Double?
    }

    struct MappedWindow {
        let used: Int
        let limit: Int
        let resetAt: Date?
    }

    static func map(window: UsageWindow) -> MappedWindow? {
        let resetAt = window.resetsAt.flatMap(parseRFC3339)

        if let used = window.used, let limit = window.limit, limit > 0 {
            let u = Int((used).rounded())
            let l = max(1, Int((limit).rounded()))
            return MappedWindow(used: max(0, u), limit: l, resetAt: resetAt)
        }

        if let utilization = window.utilization {
            let clamped = min(100, max(0, utilization))
            let used = Int(clamped.rounded())
            return MappedWindow(used: used, limit: 100, resetAt: resetAt)
        }

        return nil
    }

    static func parseRFC3339(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: trimmed) { return d }

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: trimmed)
    }

    static func describeHTTPFailure(statusCode: Int, body: Data) -> String {
        // Never include credentials; attempt to extract safe error message.
        if let message = extractAPIErrorMessage(from: body) {
            return "Anthropic OAuth usage HTTP \(statusCode): \(message)"
        }
        return "Anthropic OAuth usage HTTP \(statusCode)."
    }

    static func extractAPIErrorMessage(from body: Data) -> String? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        if let envelope = try? decoder.decode(OAuthUsageResponse.self, from: body) {
            if envelope.type == "error" {
                let message = envelope.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let message, !message.isEmpty { return message }
            }
        }

        if let obj = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) as? [String: Any] {
            if let msg = obj["message"] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return msg.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
                let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }

        if let text = String(data: body, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.count > 200 ? String(trimmed.prefix(200)) : trimmed
            }
        }

        return nil
    }
}

