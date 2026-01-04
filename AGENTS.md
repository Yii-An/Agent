# Repository Guidelines

## Project Structure & Module Organization

- `Package.swift`: Swift Package Manager manifest (macOS 14.0+).
- `Flux/`: executable target sources.
  - `Models/`: domain models (e.g., `Account`, `QuotaSnapshot`, `ProxyStatus`, `FailoverEvent`).
  - `ViewModels/`: MVVM state/orchestration (`AppState` as the single source of truth).
  - `Views/`: SwiftUI UI (`MenuBarContentView`, `SettingsView`, reusable row/progress views).
  - `Services/`: integrations and business logic (`QuotaService`, `ConfigScanService`, `ProxyService`, `FailoverService`, `NotificationService`).
    - `Services/Providers/`: provider adapters (e.g., `ClaudeQuotaClient`).
  - `Infrastructure/`: dependency wiring (`AppEnvironment`).

## Build, Test, and Development Commands

- `swift build`: compile the app.
- `swift run Flux`: run the menu bar app from Terminal (menu bar icon appears while the process is running).
- `swift package clean`: clear build artifacts when diagnosing build issues.

## Coding Style & Naming Conventions

- Swift 5.9+, SwiftUI, async/await. Keep UI mutations on `@MainActor`; prefer `actor` for shared mutable service state.
- Indentation: 4 spaces. Prefer explicit access control and small, focused types/functions.
- Naming:
  - Types/files: `PascalCase` and file name matches the primary type (e.g., `QuotaService.swift`).
  - Members: `camelCase`.
  - Protocols: suffix with `Protocol` (e.g., `QuotaServiceProtocol`).

## Testing Guidelines

- No test target is configured yet.
- If you add tests, use XCTest in `Tests/FluxTests/` and name tests `test_<behavior>()`. Run with `swift test`.

## Commit & Pull Request Guidelines

- Git history may not be available in some environments; recommended commit format: `S<step>: <short summary>` (e.g., `S3: quota refresh scheduling`).
- PRs should include: a short description, manual test notes, and screenshots for UI changes (Menu Bar + Settings).

## Security & Configuration Tips

- Do not log or persist API keys/tokens. Credential parsing must be best-effort and in-memory only.
- CLIProxyAPI defaults to `http://127.0.0.1:8080`; override with `FLUX_CLIPROXYAPI_BASE_URL` and optional `FLUX_CLIPROXYAPI_MANAGEMENT_KEY`.
