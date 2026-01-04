import Foundation

/// Gemini (Google Generative Language API) uses an API key (query parameter).
/// Quota is best-effort via rate-limit response headers if present.
struct GeminiQuotaClient: ProviderQuotaClient {
    let provider: ProviderType = .gemini

    private static let modelsURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!

    func fetchQuota(
        for account: Account,
        credential: ProviderCredential,
        httpClient: HTTPClient
    ) async throws -> QuotaSnapshot {
        guard account.provider == .gemini else {
            throw QuotaError.unsupportedProvider(provider: account.provider)
        }

        let secret = credential.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            throw QuotaError.missingCredential(provider: .gemini, hint: "Empty API key.")
        }

        let url: URL
        let shouldUseAPIKeyQuery = secret.hasPrefix("AIza")
        if shouldUseAPIKeyQuery {
            guard var components = URLComponents(url: Self.modelsURL, resolvingAgainstBaseURL: false) else {
                throw QuotaError.invalidResponse(reason: "Invalid Gemini models URL.")
            }
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: "key", value: secret))
            components.queryItems = items
            guard let built = components.url else {
                throw QuotaError.invalidResponse(reason: "Failed to build Gemini models URL.")
            }
            url = built
        } else {
            url = Self.modelsURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !shouldUseAPIKeyQuery {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await httpClient.data(for: request)

        guard (200..<300).contains(response.statusCode) else {
            throw QuotaError.invalidResponse(
                reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data)
            )
        }

        let now = Date()
        let parsed = Self.parseRateLimits(from: response, now: now)

        return QuotaSnapshot(
            accountId: account.id,
            used: parsed.used,
            limit: parsed.limit,
            updatedAt: now,
            resetAt: parsed.resetAt
        )
    }
}

private extension GeminiQuotaClient {
    struct ParsedRate {
        let used: Int
        let limit: Int
        let resetAt: Date?
    }

    static func parseRateLimits(from response: HTTPURLResponse, now: Date) -> ParsedRate {
        // Try common rate-limit header conventions (RFC + vendor variants).
        let candidates: [(limit: String, remaining: String, reset: String)] = [
            ("ratelimit-limit", "ratelimit-remaining", "ratelimit-reset"),
            ("x-ratelimit-limit-requests", "x-ratelimit-remaining-requests", "x-ratelimit-reset-requests"),
            ("x-ratelimit-limit", "x-ratelimit-remaining", "x-ratelimit-reset"),
            ("x-rate-limit-limit", "x-rate-limit-remaining", "x-rate-limit-reset")
        ]

        for c in candidates {
            if let parsed = parseWindow(
                from: response,
                limitHeader: c.limit,
                remainingHeader: c.remaining,
                resetHeader: c.reset,
                now: now
            ) {
                return parsed
            }
        }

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

        if let seconds = parseDurationSeconds(trimmed) {
            return now.addingTimeInterval(seconds)
        }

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

        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: trimmed) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: trimmed)
    }

    static func parseDurationSeconds(_ value: String) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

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
            return "Gemini HTTP \(statusCode): \(message)"
        }
        return "Gemini HTTP \(statusCode)."
    }

    static func extractAPIErrorMessage(from body: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) as? [String: Any] {
            if let err = obj["error"] as? [String: Any] {
                if let msg = err["message"] as? String {
                    let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
                if let status = err["status"] as? String {
                    let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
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
