# Flux - Codebase Summary

**Version**: 1.0.0
**Last Updated**: January 4, 2026

---

## Quick Reference

| Metric | Value |
|--------|-------|
| Swift Version | 5.9+ |
| Target OS | macOS 14.0+ |
| Architecture | MVVM |
| Build System | Swift Package Manager |
| Total Files | 22 Swift files |
| Lines of Code | ~3,500 |

---

## Directory Structure

```
Agent/
├── Package.swift                 # SPM manifest
├── CLAUDE.md                     # Project documentation for AI assistants
├── docs/                         # Detailed documentation
│   ├── project-overview-prd.md
│   ├── architecture-code-standards.md
│   └── codebase-summary.md (this file)
├── state.json                    # AutoFlow task state
├── todo.md                       # Task checklist
└── Flux/                         # Main source directory
    ├── FluxApp.swift             # App entry point
    ├── Infrastructure/           # DI and setup
    ├── Models/                   # Data structures
    ├── Services/                 # Business logic
    │   └── Providers/            # Provider-specific clients
    ├── ViewModels/               # State management
    └── Views/                    # UI components
```

---

## File Inventory

### Entry Point
| File | Lines | Purpose |
|------|-------|---------|
| `FluxApp.swift` | 35 | App struct, MenuBarExtra, Settings scene |

### Infrastructure
| File | Lines | Purpose |
|------|-------|---------|
| `AppEnvironment.swift` | 25 | Dependency injection container |

### Models (6 files)
| File | Lines | Purpose |
|------|-------|---------|
| `Account.swift` | 27 | Account data (provider, label, sourcePath) |
| `AppMode.swift` | 20 | Monitor/Full mode enum |
| `ProviderType.swift` | 20 | Provider enum with display names |
| `QuotaSnapshot.swift` | 35 | Quota data with computed properties |
| `ProxyStatus.swift` | 25 | CLIProxyAPI status model |
| `FailoverEvent.swift` | 30 | Failover action log |

### Services (6 files)
| File | Lines | Purpose |
|------|-------|---------|
| `QuotaService.swift` | 280 | Core quota fetching + CredentialResolver |
| `ConfigScanService.swift` | 150 | CLI config discovery |
| `ProxyService.swift` | 120 | CLIProxyAPI integration |
| `FailoverService.swift` | 100 | Auto-switch logic |
| `NotificationService.swift` | 190 | macOS notifications |

### Provider Clients (4 files)
| File | Lines | Purpose |
|------|-------|---------|
| `ClaudeQuotaClient.swift` | 180 | Anthropic OAuth usage API |
| `CodexQuotaClient.swift` | 200 | ChatGPT wham/usage API |
| `GeminiQuotaClient.swift` | 215 | Google Cloud Code Assist API |
| `OpenCodeQuotaClient.swift` | 210 | OpenCode quota API |

### ViewModels (1 file)
| File | Lines | Purpose |
|------|-------|---------|
| `AppState.swift` | 400 | Central state, refresh logic, backoff |

### Views (4 files)
| File | Lines | Purpose |
|------|-------|---------|
| `MenuBarContentView.swift` | 175 | Main popover UI |
| `AccountRowView.swift` | 80 | Account display row |
| `QuotaProgressView.swift` | 60 | Progress bar component |
| `SettingsView.swift` | 150 | Settings window |

---

## Key Types

### Protocols

```swift
protocol QuotaServiceProtocol {
    func fetchQuota(for account: Account) async throws -> QuotaSnapshot
}

protocol ConfigScanServiceProtocol {
    func scanAccounts() async throws -> [Account]
}

protocol ProxyServiceProtocol {
    func getStatus() async throws -> ProxyStatus
    func setRoute(provider: String) async throws
}

protocol ProviderQuotaClient: Sendable {
    var provider: ProviderType { get }
    func fetchQuota(for:credential:httpClient:) async throws -> QuotaSnapshot
}

protocol CredentialResolving: Sendable {
    func resolveCredential(for account: Account) async throws -> ProviderCredential
}

protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}
```

### Enums

```swift
enum ProviderType: String, Codable, CaseIterable {
    case claude, codex, gemini, opencode
}

enum AppMode: String, Codable, CaseIterable {
    case monitor, full
}

enum QuotaError: Error, Sendable {
    case missingCredential(provider:hint:)
    case unsupportedProvider(provider:)
    case invalidResponse(reason:)
    case rateLimited(retryAfterSeconds:)
    case networkError(underlying:)
}
```

---

## Data Flow

### Startup Sequence

```
FluxApp.init()
    ├── Create AppState()
    ├── Create AppEnvironment()
    └── Setup MenuBarExtra + Settings

MenuBarContentView.task
    └── appState.startOnLaunchIfNeeded()
        ├── scanAccounts(using: configScanService)
        └── refreshQuotas(using: quotaService)
```

### Quota Refresh Flow

```
AppState.refreshQuotas()
    ├── For each account (parallel):
    │   └── quotaService.fetchQuota(account)
    │       ├── credentialResolver.resolveCredential()
    │       └── providerClient.fetchQuota()
    ├── Update quotaByAccount[id] = snapshot
    ├── Update quotaErrorByAccount[id] = error (if any)
    └── Evaluate failover (Full mode only)
```

### Failover Flow (Full Mode)

```
AppState.evaluateFailover()
    ├── Check quota levels
    ├── If activeProvider > criticalThreshold:
    │   ├── Find next available provider
    │   ├── proxyService.setRoute(newProvider)
    │   ├── Log FailoverEvent
    │   └── notificationService.notifyFailover()
```

---

## State Management

### AppState Published Properties

```swift
// Core data
@Published var accounts: [Account]
@Published var quotaByAccount: [UUID: QuotaSnapshot]
@Published var quotaErrorByAccount: [UUID: String]

// UI state
@Published var isRefreshingQuotas: Bool
@Published var isScanningAccounts: Bool
@Published var lastRefreshAt: Date?
@Published var statusMessage: String?

// Mode
@Published var mode: AppMode

// Proxy (Full mode)
@Published var proxyStatus: ProxyStatus?
@Published var proxySelectedProvider: String?
@Published var isProxyRunning: Bool

// Failover
@Published var failoverEvents: [FailoverEvent]
@Published var failoverWarningThreshold: Double
@Published var failoverCriticalThreshold: Double
```

### Persistence

| Key | Type | Default |
|-----|------|---------|
| `flux.mode` | String | "monitor" |
| `flux.failover.warningThreshold` | Double | 0.80 |
| `flux.failover.criticalThreshold` | Double | 0.95 |

---

## API Integration

### Provider Endpoints

| Provider | Base URL | Auth Header |
|----------|----------|-------------|
| Claude | `api.anthropic.com` | `Authorization: Bearer {token}` |
| Codex | `chatgpt.com` | `Authorization: Bearer {token}` |
| Gemini | `cloudcode-pa.googleapis.com` | `Authorization: Bearer {token}` |
| OpenCode | varies | varies |

### CLIProxyAPI (Full Mode)

| Endpoint | Method | Purpose |
|----------|--------|---------|
| `/status` | GET | Get proxy status |
| `/providers` | GET | List available providers |
| `/route` | POST | Switch active provider |

---

## Build Commands

```bash
# Development build
swift build

# Run
swift run

# Release build
swift build -c release

# Clean
swift package clean

# Resolve dependencies
swift package resolve
```

---

## Common Tasks

### Add a New Provider

1. Add to `ProviderType.swift`:
   ```swift
   case newProvider
   var displayName: String { "New Provider" }
   ```

2. Create `NewProviderQuotaClient.swift`:
   ```swift
   struct NewProviderQuotaClient: ProviderQuotaClient {
       let provider: ProviderType = .newProvider
       func fetchQuota(...) async throws -> QuotaSnapshot { ... }
   }
   ```

3. Update `ConfigScanService.swift`:
   ```swift
   private func scanNewProvider() async -> [Account] { ... }
   ```

4. Register in `AppEnvironment.swift`:
   ```swift
   .newProvider: NewProviderQuotaClient()
   ```

### Debug Quota Fetching

```swift
// Add to ProviderQuotaClient implementation:
print("[\(provider)] Request: \(request.url?.absoluteString ?? "")")
print("[\(provider)] Response: \(response.statusCode)")
```

### Test Without Real APIs

Use stub services:
```swift
AppEnvironment(
    quotaService: QuotaServiceStub(),
    proxyService: ProxyServiceStub()
)
```

---

## Dependencies

**None** - Flux uses only Apple frameworks:
- Foundation
- SwiftUI
- AppKit
- UserNotifications
