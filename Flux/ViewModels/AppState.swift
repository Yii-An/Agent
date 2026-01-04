import Foundation
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var mode: AppMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "flux.mode")
            if mode != .full {
                stopProxyMonitoring()
                proxyStatus = nil
                proxySelectedProvider = nil
                proxyErrorMessage = nil
                isProxyRunning = false
            }
        }
    }
    @Published var accounts: [Account] = []
    @Published var selectedAccountId: UUID? = nil
    @Published var quotaByAccount: [UUID: QuotaSnapshot] = [:]
    @Published var quotaErrorByAccount: [UUID: String] = [:]
    @Published var lastRefreshAt: Date? = nil
    @Published var isProxyRunning: Bool = false
    @Published var proxyStatus: ProxyStatus? = nil
    @Published var proxySelectedProvider: String? = nil
    @Published var proxyErrorMessage: String? = nil
    @Published var isRefreshingProxyStatus: Bool = false
    @Published var failoverEvents: [FailoverEvent] = []
    @Published var failoverWarningThreshold: Double {
        didSet { normalizeAndPersistFailoverThresholdsIfNeeded() }
    }
    @Published var failoverCriticalThreshold: Double {
        didSet { normalizeAndPersistFailoverThresholdsIfNeeded() }
    }
    @Published var statusMessage: String? = nil
    @Published var isScanningAccounts: Bool = false
    @Published var isRefreshingQuotas: Bool = false

    private var didInitialBoot = false
    private var quotaRefreshLoopTask: Task<Void, Never>?
    private var inFlightQuotaRefreshTask: Task<Void, Never>?
    private var quotaBackoff = BackoffState()
    private var proxyStatusLoopTask: Task<Void, Never>?
    private var inFlightProxyStatusTask: Task<Void, Never>?
    private var inFlightProxyControlTask: Task<Void, Never>?
    private var proxyBackoff = BackoffState()
    private var isAdjustingFailoverThresholds = false
    private var isEvaluatingFailover = false
    private let notificationService = NotificationService()
    private let failoverService = FailoverService()

    init() {
        let saved = UserDefaults.standard.string(forKey: "flux.mode") ?? "monitor"
        self.mode = AppMode(rawValue: saved) ?? .monitor

        let defaults = UserDefaults.standard
        let warning = (defaults.object(forKey: "flux.failover.warningThreshold") as? Double) ?? 0.80
        let critical = (defaults.object(forKey: "flux.failover.criticalThreshold") as? Double) ?? 0.95
        let normalized = Self.normalizeThresholds(warning: warning, critical: critical)
        self.failoverWarningThreshold = normalized.warning
        self.failoverCriticalThreshold = normalized.critical
    }

    func startOnLaunchIfNeeded(
        configService: ConfigScanServiceProtocol,
        quotaService: QuotaServiceProtocol
    ) {
        guard !didInitialBoot else { return }
        didInitialBoot = true

        Task {
            await scanAccounts(using: configService)
            await refreshQuotas(using: quotaService, trigger: .auto)
            startQuotaRefreshLoopIfNeeded(using: quotaService)
        }
    }

    func scanAccounts(using service: ConfigScanServiceProtocol) async {
        isScanningAccounts = true
        defer { isScanningAccounts = false }

        do {
            let scanned = try await service.scanAccounts()
            accounts = scanned
            statusMessage = "Found \(scanned.count) account(s)"
        } catch {
            statusMessage = "Scan failed: \(error.localizedDescription)"
        }
    }

    func rescanAndRefresh(
        configService: ConfigScanServiceProtocol,
        quotaService: QuotaServiceProtocol
    ) async {
        await scanAccounts(using: configService)
        await refreshQuotas(using: quotaService, trigger: .manual)
    }

    func startQuotaRefreshLoopIfNeeded(using quotaService: QuotaServiceProtocol) {
        guard quotaRefreshLoopTask == nil else { return }

        quotaRefreshLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                let delay = self.quotaBackoff.nextDelaySeconds(
                    baseSeconds: 60,
                    maxSeconds: 15 * 60
                )

                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    break
                }

                await self.refreshQuotas(using: quotaService, trigger: .auto)
            }
        }
    }

    func requestManualQuotaRefresh(using quotaService: QuotaServiceProtocol) {
        Task { @MainActor in
            await refreshQuotas(using: quotaService, trigger: .manual)
        }
    }

    func startProxyMonitoringIfNeeded(using proxyService: ProxyServiceProtocol) {
        guard mode == .full else { return }
        guard proxyStatusLoopTask == nil else { return }

        proxyStatusLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if self.mode != .full { break }
                await self.refreshProxyStatus(using: proxyService)

                let delay = self.proxyBackoff.nextDelaySeconds(baseSeconds: 10, maxSeconds: 60)
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    break
                }
            }
            self.proxyStatusLoopTask = nil
        }
    }

    func stopProxyMonitoring() {
        proxyStatusLoopTask?.cancel()
        proxyStatusLoopTask = nil
        inFlightProxyStatusTask?.cancel()
        inFlightProxyStatusTask = nil
        inFlightProxyControlTask?.cancel()
        inFlightProxyControlTask = nil
        isRefreshingProxyStatus = false
    }

    func requestProxyStatusRefresh(using proxyService: ProxyServiceProtocol) {
        guard mode == .full else { return }
        inFlightProxyStatusTask?.cancel()
        inFlightProxyStatusTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshProxyStatus(using: proxyService)
        }
    }

    func requestProxyStart(using proxyService: ProxyServiceProtocol) {
        guard mode == .full else { return }
        inFlightProxyControlTask?.cancel()
        inFlightProxyControlTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.proxyErrorMessage = nil
            do {
                try await proxyService.start()
                await self.refreshProxyStatus(using: proxyService)
            } catch {
                self.proxyBackoff.record(success: false)
                self.isProxyRunning = false
                self.proxyErrorMessage = Self.sanitizeError(error)
            }
        }
    }

    func requestProxyStop(using proxyService: ProxyServiceProtocol) {
        guard mode == .full else { return }
        inFlightProxyControlTask?.cancel()
        inFlightProxyControlTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.proxyErrorMessage = nil
            do {
                try await proxyService.stop()
                await self.refreshProxyStatus(using: proxyService)
            } catch {
                self.proxyBackoff.record(success: false)
                self.proxyErrorMessage = Self.sanitizeError(error)
            }
        }
    }

    func requestProxyRouteSwitch(to provider: String, using proxyService: ProxyServiceProtocol) {
        guard mode == .full else { return }
        let trimmed = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        proxySelectedProvider = trimmed
        inFlightProxyControlTask?.cancel()
        inFlightProxyControlTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.proxyErrorMessage = nil
            do {
                try await proxyService.switchRoute(to: trimmed)
                await self.refreshProxyStatus(using: proxyService)
            } catch {
                self.proxyBackoff.record(success: false)
                self.proxyErrorMessage = Self.sanitizeError(error)
            }
        }
    }

    func clearFailoverEvents() {
        failoverEvents.removeAll()
        statusMessage = "Failover history cleared"
    }

    private func refreshQuotas(using quotaService: QuotaServiceProtocol, trigger: RefreshTrigger) async {
        if trigger == .auto, isRefreshingQuotas {
            return
        }

        inFlightQuotaRefreshTask?.cancel()
        let accountsSnapshot = accounts.filter { $0.isActive }

        inFlightQuotaRefreshTask = Task { @MainActor [weak self, quotaService] in
            guard let self else { return }
            isRefreshingQuotas = true
            defer { isRefreshingQuotas = false }

            let result: RefreshResult = await withTaskGroup(of: PerAccountResult.self) { group in
                for account in accountsSnapshot {
                    group.addTask {
                        do {
                            let quota = try await quotaService.fetchQuota(for: account)
                            return PerAccountResult(accountId: account.id, result: .success(quota))
                        } catch {
                            return PerAccountResult(accountId: account.id, result: .failure(error))
                        }
                    }
                }

                var successes: [UUID: QuotaSnapshot] = [:]
                var errors: [UUID: String] = [:]
                var maxRetryAfter: Int? = nil

                for await item in group {
                    switch item.result {
                    case let .success(quota):
                        successes[item.accountId] = quota
                    case let .failure(error):
                        if let quotaError = error as? QuotaError, case let .rateLimited(retryAfterSeconds) = quotaError {
                            if let retryAfterSeconds {
                                maxRetryAfter = max(maxRetryAfter ?? 0, retryAfterSeconds)
                            }
                        }
                        errors[item.accountId] = Self.sanitizeError(error)
                    }
                }

                return RefreshResult(
                    successes: successes,
                    errors: errors,
                    maxRetryAfterSeconds: maxRetryAfter
                )
            }

            if Task.isCancelled {
                return
            }

            if !result.successes.isEmpty {
                for (id, quota) in result.successes {
                    quotaByAccount[id] = quota
                }
            }

            quotaErrorByAccount = result.errors
            lastRefreshAt = Date()

            if let retryAfter = result.maxRetryAfterSeconds, retryAfter > 0 {
                quotaBackoff.setNextDelayOverride(seconds: TimeInterval(retryAfter))
            }

            let total = accountsSnapshot.count
            let ok = result.successes.count
            let failed = result.errors.count
            if total == 0 {
                statusMessage = "No active accounts"
            } else if ok > 0 {
                quotaBackoff.record(success: true)
                statusMessage = "Quota updated: \(ok)/\(total) (fail: \(failed))"
            } else {
                quotaBackoff.record(success: false)
                statusMessage = "Quota refresh failed (\(failed)/\(total))"
            }

            self.normalizeAndPersistFailoverThresholdsIfNeeded()
            self.sendQuotaNotificationsIfNeeded(activeAccounts: accountsSnapshot)
        }
    }

    private func refreshProxyStatus(using proxyService: ProxyServiceProtocol) async {
        guard mode == .full else { return }
        if isRefreshingProxyStatus { return }

        isRefreshingProxyStatus = true
        defer { isRefreshingProxyStatus = false }

        do {
            var status = try await proxyService.fetchStatus()
            status.lastCheckedAt = Date()

            proxyStatus = status
            isProxyRunning = status.isRunning
            proxyErrorMessage = nil
            proxyBackoff.record(success: true)

            if proxySelectedProvider == nil {
                proxySelectedProvider = status.activeProvider ?? status.availableProviders.first
            } else if let selected = proxySelectedProvider,
                      !status.availableProviders.isEmpty,
                      !status.availableProviders.contains(selected) {
                proxySelectedProvider = status.availableProviders.first
            }

            await evaluateFailoverIfNeeded(proxyService: proxyService, latestStatus: status)
        } catch {
            proxyBackoff.record(success: false)
            isProxyRunning = false
            proxyErrorMessage = Self.sanitizeError(error)
            proxyStatus = ProxyStatus(
                isRunning: false,
                activeProvider: proxySelectedProvider ?? proxyStatus?.activeProvider,
                availableProviders: proxyStatus?.availableProviders ?? [],
                lastCheckedAt: Date()
            )
        }
    }

    private func evaluateFailoverIfNeeded(proxyService: ProxyServiceProtocol, latestStatus: ProxyStatus) async {
        guard mode == .full else { return }
        guard !isEvaluatingFailover else { return }

        isEvaluatingFailover = true
        defer { isEvaluatingFailover = false }

        let thresholds = FailoverService.Thresholds(
            warning: failoverWarningThreshold,
            critical: failoverCriticalThreshold
        )

        let result = await failoverService.evaluateAndFailoverIfNeeded(
            mode: mode,
            thresholds: thresholds,
            proxyStatus: latestStatus,
            accounts: accounts,
            quotaByAccount: quotaByAccount,
            proxyService: proxyService,
            notificationService: notificationService
        )

        if let event = result.event {
            failoverEvents.insert(event, at: 0)
            if failoverEvents.count > 100 {
                failoverEvents.removeLast(failoverEvents.count - 100)
            }

            if event.success {
                statusMessage = "Failover: \(event.fromProvider ?? "Unknown") → \(event.toProvider ?? "Unknown")"
            } else {
                statusMessage = "Failover failed: \(event.reason)"
            }
        }

        if let updated = result.updatedStatus {
            proxyStatus = updated
            isProxyRunning = updated.isRunning
            proxySelectedProvider = updated.activeProvider ?? proxySelectedProvider
        }
    }
}

private extension AppState {
    enum RefreshTrigger: Sendable {
        case auto
        case manual
    }

    struct PerAccountResult: Sendable {
        let accountId: UUID
        let result: Result<QuotaSnapshot, Error>
    }

    struct RefreshResult: Sendable {
        let successes: [UUID: QuotaSnapshot]
        let errors: [UUID: String]
        let maxRetryAfterSeconds: Int?
    }

    struct BackoffState {
        private(set) var failureStreak: Int = 0
        private var nextDelayOverrideSeconds: TimeInterval? = nil

        mutating func record(success: Bool) {
            if success {
                failureStreak = 0
            } else {
                failureStreak = min(failureStreak + 1, 8)
            }
        }

        mutating func setNextDelayOverride(seconds: TimeInterval) {
            let clamped = max(0, seconds)
            nextDelayOverrideSeconds = max(nextDelayOverrideSeconds ?? 0, clamped)
        }

        mutating func nextDelaySeconds(baseSeconds: TimeInterval, maxSeconds: TimeInterval) -> TimeInterval {
            let base = max(1, baseSeconds)
            let cap = max(base, maxSeconds)
            let computed = min(cap, base * pow(2, Double(failureStreak)))

            let override = nextDelayOverrideSeconds
            nextDelayOverrideSeconds = nil
            if let override {
                return min(cap, max(computed, override))
            }
            return computed
        }
    }

    static func sanitizeError(_ error: Error) -> String {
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

    static func normalizeThresholds(warning: Double, critical: Double) -> (warning: Double, critical: Double) {
        var w = min(1, max(0, warning))
        var c = min(1, max(0, critical))

        if c < w {
            swap(&w, &c)
        }

        // Enforce a small gap to prevent degenerate configurations.
        let minGap = 0.01
        if (c - w) < minGap {
            c = min(1, w + minGap)
        }

        return (w, c)
    }
}

private extension AppState {
    func normalizeAndPersistFailoverThresholdsIfNeeded() {
        guard !isAdjustingFailoverThresholds else { return }
        isAdjustingFailoverThresholds = true
        defer { isAdjustingFailoverThresholds = false }

        let normalized = Self.normalizeThresholds(warning: failoverWarningThreshold, critical: failoverCriticalThreshold)
        failoverWarningThreshold = normalized.warning
        failoverCriticalThreshold = normalized.critical

        let defaults = UserDefaults.standard
        defaults.set(normalized.warning, forKey: "flux.failover.warningThreshold")
        defaults.set(normalized.critical, forKey: "flux.failover.criticalThreshold")
    }

    func sendQuotaNotificationsIfNeeded(activeAccounts: [Account]) {
        // Notify per provider type, using the maximum utilization across active accounts.
        let grouped = Dictionary(grouping: activeAccounts, by: { $0.provider })
        for (provider, providerAccounts) in grouped {
            let snapshots = providerAccounts.compactMap { quotaByAccount[$0.id] }.filter { $0.limit > 0 }
            guard let maxUsage = snapshots.map(\.usagePercent).max() else { continue }

            if maxUsage >= failoverCriticalThreshold {
                Task {
                    await notificationService.notifyQuotaCritical(
                        provider: provider.displayName,
                        usagePercent: maxUsage,
                        threshold: failoverCriticalThreshold
                    )
                }
            } else if maxUsage >= failoverWarningThreshold {
                Task {
                    await notificationService.notifyQuotaWarning(
                        provider: provider.displayName,
                        usagePercent: maxUsage,
                        threshold: failoverWarningThreshold
                    )
                }
            }
        }
    }
}
