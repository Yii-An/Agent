# Flux - macOS AI CLI Quota Monitor

## Overview

Flux is a native macOS menu bar application that monitors API quotas for multiple AI CLI tools (Claude Code, Codex, Gemini CLI, OpenCode). It automatically discovers accounts by scanning local CLI configurations and displays real-time quota usage.

## Project Structure

```
Agent/
├── Package.swift              # SPM package definition (macOS 14.0+, Swift 5.9)
├── Flux/
│   ├── FluxApp.swift          # App entry point, MenuBarExtra setup
│   ├── Infrastructure/
│   │   └── AppEnvironment.swift   # Dependency injection container
│   ├── Models/
│   │   ├── Account.swift          # Account model (provider, label, sourcePath)
│   │   ├── AppMode.swift          # Monitor/Full mode enum
│   │   ├── FailoverEvent.swift    # Failover event logging
│   │   ├── ProviderType.swift     # Provider enum (claude, codex, gemini, opencode)
│   │   ├── ProxyStatus.swift      # CLIProxyAPI status model
│   │   └── QuotaSnapshot.swift    # Quota data (used, limit, resetAt)
│   ├── Services/
│   │   ├── ConfigScanService.swift    # Scans ~/.claude, ~/.codex, etc.
│   │   ├── FailoverService.swift      # Auto-switch on quota exceeded
│   │   ├── NotificationService.swift  # macOS notifications (quota alerts)
│   │   ├── ProxyService.swift         # CLIProxyAPI integration
│   │   ├── QuotaService.swift         # Core quota fetching + CredentialResolver
│   │   └── Providers/
│   │       ├── ClaudeQuotaClient.swift    # Anthropic OAuth usage API
│   │       ├── CodexQuotaClient.swift     # ChatGPT wham/usage API
│   │       ├── GeminiQuotaClient.swift    # Google Cloud Code Assist API
│   │       └── OpenCodeQuotaClient.swift  # OpenCode quota API
│   ├── ViewModels/
│   │   └── AppState.swift         # Main state: accounts, quotas, refresh logic
│   └── Views/
│       ├── AccountRowView.swift       # Account row with quota bar
│       ├── MenuBarContentView.swift   # Main menu bar popover
│       ├── QuotaProgressView.swift    # Quota progress bar component
│       └── SettingsView.swift         # Settings window (thresholds, proxy)
```

## Architecture

### MVVM Pattern
- **Models**: Data structures (Account, QuotaSnapshot, etc.)
- **ViewModels**: AppState manages all application state
- **Views**: SwiftUI views with @EnvironmentObject bindings

### Dependency Injection
- `AppEnvironment` holds service instances
- Services use protocol-based design for testability
- Injected via `.environmentObject()` in SwiftUI

## Two Operating Modes

### Monitor Mode (Default)
- Scans local CLI configs for accounts
- Fetches quota from each provider's API
- Displays usage in menu bar
- Sends notifications on threshold breach

### Full Mode
- All Monitor features plus:
- CLIProxyAPI integration (localhost:8080)
- Proxy status monitoring
- Route switching between providers
- Automatic failover on quota exceeded

## Provider API Endpoints

| Provider | Config Location | Token Path | Quota API |
|----------|-----------------|------------|-----------|
| Claude | `~/.claude/settings.json` | `env.ANTHROPIC_AUTH_TOKEN` | `api.anthropic.com/api/oauth/usage` |
| Codex | `~/.codex/auth.json` | `tokens.access_token` | `chatgpt.com/backend-api/wham/usage` |
| Gemini | `~/.gemini/oauth_creds.json` | `access_token` | `cloudcode-pa.googleapis.com/v1internal` |
| OpenCode | `~/.opencode/` | varies | Provider-specific |

## Key Components

### CredentialResolver
Extracts OAuth tokens from CLI config files:
- Supports nested paths (`env.ANTHROPIC_AUTH_TOKEN`)
- Handles JSON and TOML formats
- Never logs or persists credentials

### QuotaService
Routes quota requests to provider-specific clients:
```swift
QuotaService(providerClients: [
    .claude: ClaudeQuotaClient(),
    .codex: CodexQuotaClient(),
    .gemini: GeminiQuotaClient(),
    .opencode: OpenCodeQuotaClient()
])
```

### AppState
Central state management:
- `accounts: [Account]` - Discovered accounts
- `quotaByAccount: [UUID: QuotaSnapshot]` - Cached quotas
- `quotaErrorByAccount: [UUID: String]` - Error messages
- `isRefreshingQuotas: Bool` - Refresh status
- Automatic refresh with exponential backoff

### NotificationService
macOS UserNotifications with:
- Quota warning (80% threshold)
- Quota critical (95% threshold)
- Failover events
- Throttling to prevent spam

## Build & Run

```bash
# Build
swift build

# Run
swift run

# Build for release
swift build -c release
```

## Configuration

User preferences stored in UserDefaults:
- `flux.mode` - Current mode (monitor/full)
- `flux.failover.warningThreshold` - Warning threshold (default: 0.80)
- `flux.failover.criticalThreshold` - Critical threshold (default: 0.95)

## Development Notes

### SPM Limitations
- No bundle identifier in SPM builds
- UserNotifications may fail silently (handled gracefully)
- `NSApp` is nil during App.init() - use DispatchQueue.main.async

### Adding New Providers
1. Add case to `ProviderType` enum
2. Create `XxxQuotaClient` implementing `ProviderQuotaClient`
3. Add scan logic in `ConfigScanService`
4. Register in `AppEnvironment.quotaService`

### Error Handling
- `QuotaError` enum for all quota-related errors
- Exponential backoff on failures
- Graceful degradation (show error, don't crash)

## API Response Formats

### Claude (Anthropic OAuth Usage)
```json
{
  "five_hour": { "used": 50, "limit": 100, "resets_at": "..." },
  "seven_day": { "used": 200, "limit": 500 }
}
```

### Codex (ChatGPT WHAM Usage)
```json
{
  "usage": { "used": 75, "limit": 100 },
  "reset_at": "2024-01-04T00:00:00Z"
}
```

## Future Improvements

- [ ] Add unit tests
- [ ] Support for more CLI tools
- [ ] Custom refresh intervals per provider
- [ ] Export quota history
- [ ] Keyboard shortcuts
- [ ] Sparkle auto-updates (requires Xcode project)
