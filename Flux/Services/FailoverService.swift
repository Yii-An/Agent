import Foundation

actor FailoverService {
    struct Thresholds: Sendable {
        let warning: Double
        let critical: Double

        init(warning: Double, critical: Double) {
            self.warning = warning
            self.critical = critical
        }
    }

    struct Result: Sendable {
        let event: FailoverEvent?
        let updatedStatus: ProxyStatus?
    }

    private let cooldownSeconds: TimeInterval
    private var lastFailoverAt: Date?

    init(cooldownSeconds: TimeInterval = 180) {
        self.cooldownSeconds = max(0, cooldownSeconds)
    }

    func evaluateAndFailoverIfNeeded(
        mode: AppMode,
        thresholds: Thresholds,
        proxyStatus: ProxyStatus?,
        accounts: [Account],
        quotaByAccount: [UUID: QuotaSnapshot],
        proxyService: ProxyServiceProtocol,
        notificationService: NotificationService
    ) async -> Result {
        guard mode == .full else { return Result(event: nil, updatedStatus: nil) }
        guard let proxyStatus, proxyStatus.isRunning else { return Result(event: nil, updatedStatus: nil) }

        guard let activeName = Self.normalized(proxyStatus.activeProvider) else {
            return Result(event: nil, updatedStatus: nil)
        }

        let activeType = inferProviderType(fromProxyName: activeName)
        let activeUsage = activeType.flatMap { aggregatedUsagePercent(for: $0, accounts: accounts, quotaByAccount: quotaByAccount) }

        if let activeUsage {
            if activeUsage >= thresholds.critical {
                await notificationService.notifyQuotaCritical(
                    provider: activeName,
                    usagePercent: activeUsage,
                    threshold: thresholds.critical
                )
            } else if activeUsage >= thresholds.warning {
                await notificationService.notifyQuotaWarning(
                    provider: activeName,
                    usagePercent: activeUsage,
                    threshold: thresholds.warning
                )
            }
        }

        guard let activeUsage, activeUsage >= thresholds.critical else {
            return Result(event: nil, updatedStatus: nil)
        }

        if let lastFailoverAt, Date().timeIntervalSince(lastFailoverAt) < cooldownSeconds {
            return Result(event: nil, updatedStatus: nil)
        }

        let candidates = proxyStatus.availableProviders
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { $0.caseInsensitiveCompare(activeName) != .orderedSame }

        guard let target = pickTargetProvider(
            candidates: candidates,
            accounts: accounts,
            quotaByAccount: quotaByAccount,
            thresholds: thresholds
        ) else {
            let event = FailoverEvent(
                fromProvider: activeName,
                toProvider: nil,
                reason: "Failover blocked: no alternative provider available (usage \(formatPercent(activeUsage)) ≥ \(formatPercent(thresholds.critical))).",
                success: false
            )
            await notificationService.notifyFailover(event: event)
            lastFailoverAt = Date()
            return Result(event: event, updatedStatus: nil)
        }

        let reason = "Auto-switch: \(activeName) usage \(formatPercent(activeUsage)) ≥ \(formatPercent(thresholds.critical))."

        do {
            try await proxyService.switchRoute(to: target)
            lastFailoverAt = Date()

            let refreshed = try? await proxyService.fetchStatus()
            let confirmedTo = Self.normalized(refreshed?.activeProvider) ?? target

            let event = FailoverEvent(
                fromProvider: activeName,
                toProvider: confirmedTo,
                reason: reason,
                success: true
            )
            await notificationService.notifyFailover(event: event)
            return Result(event: event, updatedStatus: refreshed)
        } catch {
            lastFailoverAt = Date()
            let event = FailoverEvent(
                fromProvider: activeName,
                toProvider: target,
                reason: reason + " Switch failed: \(sanitizeError(error))",
                success: false
            )
            await notificationService.notifyFailover(event: event)
            return Result(event: event, updatedStatus: nil)
        }
    }
}

private extension FailoverService {
    static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func inferProviderType(fromProxyName name: String) -> ProviderType? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if lower.contains("claude") { return .claude }
        if lower.contains("gemini") { return .gemini }
        if lower.contains("opencode") { return .opencode }
        if lower.contains("codex") || lower.contains("openai") { return .codex }

        return nil
    }

    func aggregatedUsagePercent(
        for providerType: ProviderType,
        accounts: [Account],
        quotaByAccount: [UUID: QuotaSnapshot]
    ) -> Double? {
        let ids = accounts
            .filter { $0.isActive && $0.provider == providerType }
            .map(\.id)

        let snapshots = ids.compactMap { quotaByAccount[$0] }.filter { $0.limit > 0 }
        guard !snapshots.isEmpty else { return nil }
        return snapshots.map(\.usagePercent).max()
    }

    struct Candidate {
        let name: String
        let usage: Double?
    }

    func pickTargetProvider(
        candidates: [String],
        accounts: [Account],
        quotaByAccount: [UUID: QuotaSnapshot],
        thresholds: Thresholds
    ) -> String? {
        let mapped: [Candidate] = candidates.map { name in
            let type = inferProviderType(fromProxyName: name)
            let usage = type.flatMap { aggregatedUsagePercent(for: $0, accounts: accounts, quotaByAccount: quotaByAccount) }
            return Candidate(name: name, usage: usage)
        }

        // Prefer candidates with known usage below warning; otherwise pick lowest usage; unknown usage last.
        let knownBelowWarning = mapped
            .filter { ($0.usage ?? 2.0) < thresholds.warning }
            .sorted(by: candidateSort)

        if let first = knownBelowWarning.first {
            return first.name
        }

        let sorted = mapped.sorted(by: candidateSort)
        return sorted.first?.name
    }

    func candidateSort(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        switch (lhs.usage, rhs.usage) {
        case let (l?, r?):
            if l != r { return l < r }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case (nil, nil):
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        }
    }

    func sanitizeError(_ error: Error) -> String {
        if let quotaError = error as? QuotaError {
            return quotaError.localizedDescription
        }
        if let proxyError = error as? ProxyServiceError {
            return proxyError.localizedDescription
        }
        let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty { return "Unknown error" }
        return description.count > 200 ? String(description.prefix(200)) : description
    }

    func formatPercent(_ value: Double) -> String {
        let clamped = min(1, max(0, value))
        return clamped.formatted(.percent.precision(.fractionLength(0)))
    }
}
