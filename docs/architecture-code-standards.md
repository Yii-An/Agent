# Flux - Architecture & Code Standards

**Version**: 1.0.0
**Last Updated**: January 4, 2026

---

## Architecture Overview

Flux follows the **MVVM (Model-View-ViewModel)** pattern with protocol-based dependency injection for testability.

```
┌─────────────────────────────────────────────────────────────┐
│                        FluxApp                               │
│                    (App Entry Point)                         │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│  ┌─────────────┐    ┌─────────────┐    ┌─────────────┐     │
│  │    Views    │◄───│  ViewModels │◄───│  Services   │     │
│  │  (SwiftUI)  │    │  (AppState) │    │ (Protocols) │     │
│  └─────────────┘    └─────────────┘    └─────────────┘     │
│         │                  │                  │             │
│         ▼                  ▼                  ▼             │
│  ┌─────────────────────────────────────────────────────┐   │
│  │                      Models                          │   │
│  │  (Account, QuotaSnapshot, ProviderType, etc.)       │   │
│  └─────────────────────────────────────────────────────┘   │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

---

## Layer Responsibilities

### Models (`Flux/Models/`)

Pure data structures with no business logic.

| Model | Purpose |
|-------|---------|
| `Account` | Represents a discovered CLI account |
| `AppMode` | Monitor/Full mode enum |
| `ProviderType` | Claude/Codex/Gemini/OpenCode enum |
| `QuotaSnapshot` | Point-in-time quota data |
| `ProxyStatus` | CLIProxyAPI state |
| `FailoverEvent` | Failover action log entry |

**Standards**:
- Conform to `Codable`, `Hashable`, `Identifiable` as needed
- Use `Sendable` for cross-actor data
- Computed properties for derived values

### ViewModels (`Flux/ViewModels/`)

State management and business logic coordination.

**AppState** is the central ViewModel:
```swift
@MainActor
final class AppState: ObservableObject {
    @Published var accounts: [Account] = []
    @Published var quotaByAccount: [UUID: QuotaSnapshot] = [:]
    @Published var isRefreshingQuotas: Bool = false
    // ...
}
```

**Standards**:
- `@MainActor` annotation for thread safety
- `@Published` for observable state
- Delegate work to Services
- Handle async operations with Task

### Views (`Flux/Views/`)

SwiftUI views for presentation.

| View | Purpose |
|------|---------|
| `MenuBarContentView` | Main popover content |
| `AccountRowView` | Single account display |
| `QuotaProgressView` | Progress bar component |
| `SettingsView` | Settings window |

**Standards**:
- Use `@EnvironmentObject` for state access
- Extract reusable components
- Keep views focused on layout, not logic
- Use extensions for computed view helpers

### Services (`Flux/Services/`)

Business logic with protocol-based design.

| Service | Protocol | Purpose |
|---------|----------|---------|
| `ConfigScanService` | `ConfigScanServiceProtocol` | Scans CLI configs |
| `QuotaService` | `QuotaServiceProtocol` | Fetches quotas |
| `ProxyService` | `ProxyServiceProtocol` | CLIProxyAPI integration |
| `FailoverService` | - | Auto-switch logic |
| `NotificationService` | - | macOS notifications |

**Standards**:
- Define protocol for each service
- Use actor for concurrent services
- Inject dependencies via init
- Return typed errors

### Infrastructure (`Flux/Infrastructure/`)

Application-wide setup and DI.

**AppEnvironment** holds all service instances:
```swift
final class AppEnvironment: ObservableObject {
    let configScanService: ConfigScanServiceProtocol
    let quotaService: QuotaServiceProtocol
    let proxyService: ProxyServiceProtocol
}
```

---

## Concurrency Model

### Swift Concurrency

Flux uses Swift's structured concurrency:

```swift
// Async service methods
func fetchQuota(for account: Account) async throws -> QuotaSnapshot

// Task management in AppState
private var quotaRefreshTask: Task<Void, Never>?

// Parallel fetching
await withTaskGroup(of: (UUID, Result<QuotaSnapshot, Error>).self) { group in
    for account in accounts {
        group.addTask { ... }
    }
}
```

### Actor Usage

Services with shared mutable state use actors:

```swift
actor NotificationService {
    private var lastSentAt: [String: Date] = [:]
    // ...
}
```

### Main Actor

UI-related code uses `@MainActor`:

```swift
@MainActor
final class AppState: ObservableObject { ... }
```

---

## Provider Clients (`Flux/Services/Providers/`)

Each AI provider has a dedicated quota client:

```swift
protocol ProviderQuotaClient: Sendable {
    var provider: ProviderType { get }
    func fetchQuota(
        for account: Account,
        credential: ProviderCredential,
        httpClient: HTTPClient
    ) async throws -> QuotaSnapshot
}
```

### Implementation Pattern

```swift
struct ClaudeQuotaClient: ProviderQuotaClient {
    let provider: ProviderType = .claude

    func fetchQuota(...) async throws -> QuotaSnapshot {
        // 1. Build request with auth header
        // 2. Call API via httpClient
        // 3. Parse response
        // 4. Map to QuotaSnapshot
    }
}
```

### Adding New Providers

1. Add case to `ProviderType` enum
2. Create `XxxQuotaClient.swift` in `Services/Providers/`
3. Implement `ProviderQuotaClient` protocol
4. Add scan logic to `ConfigScanService`
5. Register in `AppEnvironment` quotaService

---

## Error Handling

### QuotaError Enum

```swift
enum QuotaError: Error, Sendable {
    case missingCredential(provider: ProviderType, hint: String?)
    case unsupportedProvider(provider: ProviderType)
    case invalidResponse(reason: String)
    case rateLimited(retryAfterSeconds: Int?)
    case networkError(underlying: Error)
}
```

### Error Display

Errors stored per-account for UI display:
```swift
@Published var quotaErrorByAccount: [UUID: String] = [:]
```

### Backoff Strategy

Exponential backoff on failures:
```swift
struct BackoffState {
    var failureCount: Int = 0
    var nextAllowedAt: Date?

    mutating func recordFailure() {
        failureCount += 1
        let delay = min(300, 5 * pow(2, Double(failureCount - 1)))
        nextAllowedAt = Date().addingTimeInterval(delay)
    }
}
```

---

## Code Standards

### Naming Conventions

| Element | Convention | Example |
|---------|------------|---------|
| Types | PascalCase | `QuotaSnapshot` |
| Properties | camelCase | `usagePercent` |
| Methods | camelCase | `fetchQuota()` |
| Constants | camelCase | `defaultTimeout` |
| Enum cases | camelCase | `.claude` |
| Files | Match primary type | `QuotaSnapshot.swift` |

### Import Order

```swift
import Foundation       // System frameworks
import SwiftUI
import UserNotifications

#if DEBUG              // Conditional imports
import OSLog
#endif
                       // Blank line
// Local imports (none in SPM single-target)
```

### Access Control

- `private` for internal implementation
- `internal` (default) for same-module access
- `public` only if building framework
- `private(set)` for read-only published properties

### Documentation

```swift
/// Fetches quota for the given account from the provider's API.
/// - Parameter account: The account to fetch quota for
/// - Returns: A snapshot of current quota usage
/// - Throws: `QuotaError` if fetch fails
func fetchQuota(for account: Account) async throws -> QuotaSnapshot
```

---

## Testing Strategy

### Unit Tests (Planned)

```swift
// Mock protocols for testing
struct MockQuotaService: QuotaServiceProtocol {
    var mockResult: Result<QuotaSnapshot, Error>

    func fetchQuota(for account: Account) async throws -> QuotaSnapshot {
        try mockResult.get()
    }
}
```

### Manual Testing Checklist

- [ ] App launches without crash
- [ ] Menu bar icon appears
- [ ] Accounts discovered correctly
- [ ] Quota refresh works
- [ ] Mode switching persists
- [ ] Notifications appear (Full mode)
- [ ] Settings save correctly

---

## Build Configuration

### Development

```bash
swift build
swift run
```

### Release

```bash
swift build -c release
```

### Clean Build

```bash
swift package clean
swift build
```

---

## Known Limitations

### SPM Constraints

1. **No bundle identifier**: UserNotifications may fail silently
2. **NSApp nil at init**: Use DispatchQueue.main.async for NSApp calls
3. **No entitlements**: Some macOS features require Xcode project

### Workarounds Applied

```swift
// FluxApp.swift - Defer NSApp access
init() {
    DispatchQueue.main.async {
        NSApp?.setActivationPolicy(.accessory)
    }
}

// NotificationService.swift - Safe center access
private var center: UNUserNotificationCenter? {
    guard Bundle.main.bundleIdentifier != nil else { return nil }
    return UNUserNotificationCenter.current()
}
```

---

## Security Considerations

1. **Credentials**: OAuth tokens read from disk, held in memory only
2. **No Logging**: Never log tokens or API keys
3. **No Persistence**: Tokens not saved by Flux
4. **HTTPS Only**: All API calls use HTTPS
5. **Local Proxy**: CLIProxyAPI runs on localhost only
