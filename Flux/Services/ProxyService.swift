import Foundation

protocol ProxyServiceProtocol: Sendable {
    func fetchStatus() async throws -> ProxyStatus
    func listProviders() async throws -> [String]
    func start() async throws
    func stop() async throws
    func switchRoute(to provider: String) async throws
}

enum ProxyServiceError: Error, Sendable {
    case invalidBaseURL(String)
    case invalidResponse(reason: String)
    case unsupportedOperation(String)
    case networkError(underlying: Error)
}

extension ProxyServiceError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .invalidBaseURL(value):
            return "Invalid proxy base URL: \(value)"
        case let .invalidResponse(reason):
            return "Proxy API invalid response: \(reason)"
        case let .unsupportedOperation(op):
            return "Proxy API unsupported operation: \(op)"
        case let .networkError(underlying):
            return "Proxy API network error: \(underlying.localizedDescription)"
        }
    }
}

final class ProxyService: ProxyServiceProtocol, @unchecked Sendable {
    struct Configuration: Sendable {
        var baseURL: URL
        var managementKey: String?
        var timeoutSeconds: TimeInterval

        static func fromProcessInfo() throws -> Configuration {
            let env = ProcessInfo.processInfo.environment

            let rawBase = (env["FLUX_CLIPROXYAPI_BASE_URL"] ?? env["FLUX_PROXY_BASE_URL"] ?? "http://127.0.0.1:8080")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let baseURL = URL(string: rawBase), baseURL.scheme != nil, baseURL.host != nil else {
                throw ProxyServiceError.invalidBaseURL(rawBase)
            }

            let managementKey = env["FLUX_CLIPROXYAPI_MANAGEMENT_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let timeout = TimeInterval(env["FLUX_CLIPROXYAPI_TIMEOUT_SECONDS"].flatMap(Double.init) ?? 3.0)

            return Configuration(
                baseURL: baseURL,
                managementKey: managementKey?.isEmpty == false ? managementKey : nil,
                timeoutSeconds: max(1, timeout)
            )
        }
    }

    private let config: Configuration
    private let httpClient: HTTPClient

    init(
        config: Configuration = (try? Configuration.fromProcessInfo()) ?? Configuration(
            baseURL: URL(string: "http://127.0.0.1:8080")!,
            managementKey: nil,
            timeoutSeconds: 3.0
        ),
        httpClient: HTTPClient = URLSessionHTTPClient()
    ) {
        self.config = config
        self.httpClient = httpClient
    }

    func fetchStatus() async throws -> ProxyStatus {
        let now = Date()
        let (data, response) = try await send(method: "GET", path: "/status", body: nil, contentType: nil)

        guard (200..<300).contains(response.statusCode) else {
            throw ProxyServiceError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }

        var status = Self.parseStatus(data: data, now: now)
        if status.availableProviders.isEmpty {
            if let providers = try? await listProviders(), !providers.isEmpty {
                status.availableProviders = providers
            }
        }
        return status
    }

    func listProviders() async throws -> [String] {
        let (data, response) = try await send(method: "GET", path: "/providers", body: nil, contentType: nil)

        guard (200..<300).contains(response.statusCode) else {
            throw ProxyServiceError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }

        let providers = Self.parseProviders(data: data)
        return providers.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func start() async throws {
        let (data, response) = try await send(method: "POST", path: "/start", body: Data(), contentType: "application/json")
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 404 {
                throw ProxyServiceError.unsupportedOperation("POST /start")
            }
            throw ProxyServiceError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }
    }

    func stop() async throws {
        let (data, response) = try await send(method: "POST", path: "/stop", body: Data(), contentType: "application/json")
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 404 {
                throw ProxyServiceError.unsupportedOperation("POST /stop")
            }
            throw ProxyServiceError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }
    }

    func switchRoute(to provider: String) async throws {
        let trimmed = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ProxyServiceError.invalidResponse(reason: "Provider is empty.")
        }

        let payload = ["provider": trimmed]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await send(method: "POST", path: "/route", body: body, contentType: "application/json")

        guard (200..<300).contains(response.statusCode) else {
            throw ProxyServiceError.invalidResponse(reason: Self.describeHTTPFailure(statusCode: response.statusCode, body: data))
        }
    }

    private func send(
        method: String,
        path: String,
        body: Data?,
        contentType: String?
    ) async throws -> (Data, HTTPURLResponse) {
        let url = config.baseURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))

        var request = URLRequest(url: url, timeoutInterval: config.timeoutSeconds)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }

        if let managementKey = config.managementKey {
            request.setValue("Bearer \(managementKey)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            request.httpBody = body
        }

        do {
            return try await httpClient.data(for: request)
        } catch let error as ProxyServiceError {
            throw error
        } catch let error as QuotaError {
            // Re-wrap quota transport errors into proxy domain without leaking request internals.
            throw ProxyServiceError.invalidResponse(reason: error.localizedDescription)
        } catch {
            throw ProxyServiceError.networkError(underlying: error)
        }
    }
}

private extension ProxyService {
    static func parseStatus(data: Data, now: Date) -> ProxyStatus {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return ProxyStatus(isRunning: true, activeProvider: nil, availableProviders: [], lastCheckedAt: now)
        }

        guard let dict = obj as? [String: Any] else {
            return ProxyStatus(isRunning: true, activeProvider: nil, availableProviders: [], lastCheckedAt: now)
        }

        let isRunning: Bool = {
            if let v = dict["isRunning"] as? Bool { return v }
            if let v = dict["running"] as? Bool { return v }
            if let v = dict["is_running"] as? Bool { return v }
            if let status = dict["status"] as? String {
                let s = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["ok", "running", "ready"].contains(s) { return true }
                if ["stopped", "down"].contains(s) { return false }
            }
            return true
        }()

        let activeProvider: String? = {
            let keys = ["activeProvider", "active_provider", "provider", "active"]
            for k in keys {
                if let s = dict[k] as? String {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            return nil
        }()

        let providers = extractStringArray(from: dict, keys: ["availableProviders", "available_providers", "providers"])

        return ProxyStatus(
            isRunning: isRunning,
            activeProvider: activeProvider,
            availableProviders: providers,
            lastCheckedAt: now
        )
    }

    static func parseProviders(data: Data) -> [String] {
        if let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            if let array = obj as? [Any] {
                return array.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }

            if let dict = obj as? [String: Any] {
                let list = extractStringArray(from: dict, keys: ["providers", "availableProviders", "available_providers"])
                if !list.isEmpty { return list }

                if let dataField = dict["data"] {
                    if let arr = dataField as? [Any] {
                        return arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                    }
                }
            }
        }
        return []
    }

    static func extractStringArray(from dict: [String: Any], keys: [String]) -> [String] {
        for key in keys {
            if let arr = dict[key] as? [Any] {
                let parsed = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !parsed.isEmpty { return parsed }
            }
            if let nested = dict[key] as? [String: Any] {
                // Allow { providers: { items: [...] } } style.
                if let items = nested["items"] as? [Any] {
                    let parsed = items.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !parsed.isEmpty { return parsed }
                }
            }
        }
        return []
    }

    static func describeHTTPFailure(statusCode: Int, body: Data) -> String {
        if let message = extractErrorMessage(from: body) {
            return "HTTP \(statusCode): \(message)"
        }
        return "HTTP \(statusCode)."
    }

    static func extractErrorMessage(from body: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) as? [String: Any] {
            if let msg = obj["message"] as? String {
                let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let err = obj["error"] as? [String: Any] {
                if let msg = err["message"] as? String {
                    let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
                if let typ = err["type"] as? String {
                    let trimmed = typ.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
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

final class ProxyServiceStub: ProxyServiceProtocol, @unchecked Sendable {
    private var status = ProxyStatus(isRunning: false, activeProvider: nil, availableProviders: [], lastCheckedAt: Date())

    func fetchStatus() async throws -> ProxyStatus {
        status.lastCheckedAt = Date()
        return status
    }

    func listProviders() async throws -> [String] {
        return status.availableProviders
    }

    func start() async throws {
        status.isRunning = true
        status.lastCheckedAt = Date()
    }

    func stop() async throws {
        status.isRunning = false
        status.lastCheckedAt = Date()
    }

    func switchRoute(to provider: String) async throws {
        status.activeProvider = provider
        status.lastCheckedAt = Date()
    }
}
