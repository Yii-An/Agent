import Foundation

final class AppEnvironment: ObservableObject {
    let configScanService: ConfigScanServiceProtocol
    let quotaService: QuotaServiceProtocol
    let proxyService: ProxyServiceProtocol

    init(
        configScanService: ConfigScanServiceProtocol = ConfigScanService(),
        quotaService: QuotaServiceProtocol = QuotaService(
            providerClients: [
                .claude: ClaudeQuotaClient(),
                .codex: CodexQuotaClient(),
                .gemini: GeminiQuotaClient(),
                .opencode: OpenCodeQuotaClient()
            ]
        ),
        proxyService: ProxyServiceProtocol = ProxyService()
    ) {
        self.configScanService = configScanService
        self.quotaService = quotaService
        self.proxyService = proxyService
    }
}
