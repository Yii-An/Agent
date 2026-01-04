import Foundation

/// Codex provider is treated as an OpenAI API key (Bearer token).
/// We estimate quota using OpenAI rate-limit response headers from a lightweight request.
struct CodexQuotaClient: ProviderQuotaClient {
    let provider: ProviderType = .codex

    private static let modelsURL = URL(string: "https://api.openai.com/v1/models")!

    func fetchQuota(
        for account: Account,
        credential: ProviderCredential,
        httpClient: HTTPClient
    ) async throws -> QuotaSnapshot {
        guard account.provider == .codex else {
            throw QuotaError.unsupportedProvider(provider: account.provider)
        }

        let token = credential.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw QuotaError.missingCredential(provider: .codex, hint: "Empty token.")
        }

        var request = URLRequest(url: Self.modelsURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await httpClient.data(for: request)

        guard (200..<300).contains(response.statusCode) else {
            throw QuotaError.invalidResponse(
                reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data)
            )
        }

        let now = Date()
        let rate = Self.parseRateLimits(from: response, now: now)

        return QuotaSnapshot(
            accountId: account.id,
            used: rate.used,
            limit: rate.limit,
            updatedAt: now,
            resetAt: rate.resetAt
        )
    }
}

private extension CodexQuotaClient {
    struct ParsedRate {
        let used: Int
        let limit: Int
        let resetAt: Date?
    }

    static func parseRateLimits(from response: HTTPURLResponse, now: Date) -> ParsedRate {
        // Prefer token-based rate limits if present; fall back to request-based.
        let tokens = parseWindow(
            from: response,
            limitHeader: "x-ratelimit-limit-tokens",
            remainingHeader: "x-ratelimit-remaining-tokens",
            resetHeader: "x-ratelimit-reset-tokens",
            now: now
        )

        let requests = parseWindow(
            from: response,
            limitHeader: "x-ratelimit-limit-requests",
            remainingHeader: "x-ratelimit-remaining-requests",
            resetHeader: "x-ratelimit-reset-requests",
            now: now
        )

        if let tokens { return tokens }
        if let requests { return requests }

        // Unknown; return 0/0 to indicate "not available".
        return ParsedRate(used: 0, limit: 0, resetAt: nil)
    }

    static func parseWindow(
        from response: HTTPURLResponse,
        limitHeader: String,
        remainingHeader: String,
        resetHeader: String,
        now: Date
    ) -> ParsedRate? {
        guard let limit = parseInt(response.value(forHTTPHeaderField: limitHeader)),
              limit > 0
        else { return nil }

        let remaining = parseInt(response.value(forHTTPHeaderField: remainingHeader)) ?? 0
        let used = max(0, limit - max(0, remaining))

        let resetAt: Date?
        if let resetValue = response.value(forHTTPHeaderField: resetHeader) {
            resetAt = parseResetDate(resetValue, now: now)
        } else {
            resetAt = nil
        }

        return ParsedRate(used: used, limit: limit, resetAt: resetAt)
    }

    static func parseInt(_ value: String?) -> Int? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let intVal = Int(trimmed) { return intVal }
        if let dbl = Double(trimmed) { return Int(dbl.rounded()) }
        return nil
    }

    static func parseResetDate(_ value: String, now: Date) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1) Relative duration like "20ms", "1s", "2m", "0.5h"
        if let seconds = parseDurationSeconds(trimmed) {
            return now.addingTimeInterval(seconds)
        }

        // 2) Unix timestamp seconds/milliseconds
        if let num = Double(trimmed) {
            if num > 1_000_000_000_000 {
                return Date(timeIntervalSince1970: num / 1000.0)
            }
            if num > 1_000_000_000 {
                return Date(timeIntervalSince1970: num)
            }
            if num > 0 {
                return now.addingTimeInterval(num)
            }
        }

        // 3) RFC3339 / ISO8601
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: trimmed) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: trimmed)
    }

    static func parseDurationSeconds(_ value: String) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Unit order matters ("ms" before "m").
        let units: [(suffix: String, multiplier: Double)] = [
            ("ms", 0.001),
            ("s", 1.0),
            ("m", 60.0),
            ("h", 3600.0),
            ("d", 86400.0)
        ]

        for (suffix, multiplier) in units {
            guard trimmed.hasSuffix(suffix) else { continue }
            let numberPart = trimmed.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let number = Double(numberPart) else { return nil }
            return max(0, number * multiplier)
        }

        return nil
    }

    static func describeHTTPFailure(statusCode: Int, body: Data) -> String {
        if let message = extractAPIErrorMessage(from: body) {
            return "OpenAI HTTP \(statusCode): \(message)"
        }
        return "OpenAI HTTP \(statusCode)."
    }

    static func extractAPIErrorMessage(from body: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) as? [String: Any] {
            if let err = obj["error"] as? [String: Any] {
                if let msg = err["message"] as? String {
                    let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
                if let type = err["type"] as? String {
                    let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            if let msg = obj["message"] as? String {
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

