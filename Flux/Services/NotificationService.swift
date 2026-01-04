import Foundation
import UserNotifications

actor NotificationService {
    enum Kind: String, Sendable {
        case quotaWarning = "flux.quota.warning"
        case quotaCritical = "flux.quota.critical"
        case failover = "flux.failover"
    }

    private enum AuthState {
        case unknown
        case granted
        case denied
        case unavailable
    }

    private var _center: UNUserNotificationCenter?
    private var authState: AuthState = .unknown
    private var lastSentAt: [String: Date] = [:]

    init() {
        // Defer UNUserNotificationCenter access to avoid crash in SPM builds
        // where bundle proxy may not be available during early init
    }

    private var center: UNUserNotificationCenter? {
        if _center == nil {
            // Safely try to get the notification center
            // This can fail in SPM command-line builds without proper bundle
            do {
                _center = try Self.safeGetNotificationCenter()
            } catch {
                authState = .unavailable
                return nil
            }
        }
        return _center
    }

    private static func safeGetNotificationCenter() throws -> UNUserNotificationCenter {
        // Check if we have a valid bundle identifier (required for notifications)
        guard Bundle.main.bundleIdentifier != nil else {
            throw NotificationError.noBundleIdentifier
        }
        return UNUserNotificationCenter.current()
    }

    private enum NotificationError: Error {
        case noBundleIdentifier
    }

    func notifyQuotaWarning(provider: String, usagePercent: Double, threshold: Double) async {
        let title = "Quota Warning"
        let body = "\(provider): \(formatPercent(usagePercent)) (≥ \(formatPercent(threshold)))"
        await send(
            kind: .quotaWarning,
            title: title,
            body: body,
            throttleKey: "quotaWarning:\(provider.lowercased())",
            minInterval: 30 * 60
        )
    }

    func notifyQuotaCritical(provider: String, usagePercent: Double, threshold: Double) async {
        let title = "Quota Critical"
        let body = "\(provider): \(formatPercent(usagePercent)) (≥ \(formatPercent(threshold)))"
        await send(
            kind: .quotaCritical,
            title: title,
            body: body,
            throttleKey: "quotaCritical:\(provider.lowercased())",
            minInterval: 10 * 60
        )
    }

    func notifyFailover(event: FailoverEvent) async {
        let title = event.success ? "Failover Succeeded" : "Failover Failed"
        let from = event.fromProvider ?? "Unknown"
        let to = event.toProvider ?? "Unknown"
        let body = "\(from) → \(to)\n\(event.reason)"
        await send(
            kind: .failover,
            title: title,
            body: body,
            throttleKey: "failover:\(from.lowercased())->\(to.lowercased())",
            minInterval: 60
        )
    }

    private func send(kind: Kind, title: String, body: String, throttleKey: String, minInterval: TimeInterval) async {
        guard shouldSend(throttleKey: throttleKey, minInterval: minInterval) else { return }
        guard await ensureAuthorized() else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = kind.rawValue

        // Coalesce using a stable identifier per throttleKey to avoid stacking duplicates.
        let identifier = "flux.\(kind.rawValue).\(stableIdentifier(from: throttleKey))"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        do {
            try await add(request)
            lastSentAt[throttleKey] = Date()
        } catch {
            // Graceful degradation: if notifications fail, do nothing.
        }
    }

    private func shouldSend(throttleKey: String, minInterval: TimeInterval) -> Bool {
        if let last = lastSentAt[throttleKey], Date().timeIntervalSince(last) < minInterval {
            return false
        }
        return true
    }

    private func ensureAuthorized() async -> Bool {
        switch authState {
        case .granted:
            return true
        case .denied, .unavailable:
            return false
        case .unknown:
            break
        }

        guard let settings = await getSettings() else {
            authState = .unavailable
            return false
        }
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authState = .granted
            return true
        case .denied:
            authState = .denied
            return false
        case .notDetermined:
            let granted = await requestAuthorization()
            authState = granted ? .granted : .denied
            return granted
        @unknown default:
            authState = .denied
            return false
        }
    }

    private func getSettings() async -> UNNotificationSettings? {
        guard let center = self.center else { return nil }
        return await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings)
            }
        }
    }

    private func requestAuthorization() async -> Bool {
        guard let center = self.center else { return false }
        return await withCheckedContinuation { continuation in
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private func add(_ request: UNNotificationRequest) async throws {
        guard let center = self.center else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            center.add(request) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func stableIdentifier(from value: String) -> String {
        // Safe identifier: lowercase alphanumerics + hyphen.
        let lower = value.lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let parts = lower.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(parts).replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(64).description
    }

    private func formatPercent(_ value: Double) -> String {
        let clamped = min(1, max(0, value))
        return clamped.formatted(.percent.precision(.fractionLength(0)))
    }
}
