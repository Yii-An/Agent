# Flux - Product Requirements Document (PRD)

**Version**: 1.0.0
**Last Updated**: January 4, 2026
**Status**: Development Complete

---

## Executive Summary

Flux is a native macOS menu bar application designed to monitor API quotas for AI coding CLI tools. It automatically discovers accounts by scanning local CLI configurations and provides real-time quota visualization with optional proxy integration for failover scenarios.

---

## Problem Statement

Developers using multiple AI coding assistants (Claude Code, Codex CLI, Gemini CLI, OpenCode) face challenges:

1. **Fragmented Monitoring**: Each CLI has its own quota tracking, requiring manual checking across tools
2. **No Unified View**: No single interface to see all provider quotas at a glance
3. **Missed Limits**: Quota exhaustion interrupts workflow without warning
4. **Manual Switching**: When one provider hits limits, manually switching to another is tedious

---

## Target Audience

### Primary Users

| Persona | Description | Key Needs |
|---------|-------------|-----------|
| **Solo Developer** | Uses 1-2 AI assistants daily | Quick quota checks, low overhead |
| **Power User** | Multiple providers, high usage | Real-time monitoring, alerts |
| **Team Lead** | Manages team AI tool access | Overview of account status |
| **DevOps Engineer** | Runs CLIProxyAPI for routing | Proxy integration, failover |

### User Stories

1. As a developer, I want to see all my AI quota usage in one place
2. As a power user, I want notifications before hitting quota limits
3. As a DevOps engineer, I want automatic failover when a provider is exhausted

---

## Core Objectives

1. **Unified Monitoring**: Single menu bar interface for all AI provider quotas
2. **Automatic Discovery**: Scan local CLI configs without manual account entry
3. **Real-time Updates**: Periodic quota refresh with visual status indicators
4. **Proactive Alerts**: Notifications at configurable thresholds (80%, 95%)
5. **Optional Proxy Integration**: CLIProxyAPI support for advanced routing

---

## Feature Specifications

### F1: Account Discovery

**Description**: Automatically scan standard CLI configuration directories

| Provider | Config Path | Token Location |
|----------|-------------|----------------|
| Claude Code | `~/.claude/` | `settings.json` → `env.ANTHROPIC_AUTH_TOKEN` |
| Codex CLI | `~/.codex/` | `auth.json` → `tokens.access_token` |
| Gemini CLI | `~/.gemini/` | `oauth_creds.json` → `access_token` |
| OpenCode | `~/.opencode/` | Configuration-dependent |

**Acceptance Criteria**:
- [ ] Scans all supported directories on launch
- [ ] Extracts OAuth tokens securely (memory only, no logging)
- [ ] Creates Account entries for each discovered config
- [ ] Supports manual rescan via UI button

### F2: Quota Monitoring

**Description**: Fetch and display quota usage from each provider's API

| Provider | API Endpoint | Data Format |
|----------|--------------|-------------|
| Claude | `api.anthropic.com/api/oauth/usage` | `five_hour.used/limit`, `seven_day` |
| Codex | `chatgpt.com/backend-api/wham/usage` | Usage windows with reset times |
| Gemini | `cloudcode-pa.googleapis.com/v1internal` | Model availability + remaining fraction |
| OpenCode | Provider-specific | Varies |

**Acceptance Criteria**:
- [ ] Fetches quota on launch and periodically (60s default)
- [ ] Shows progress bar with color coding (green/yellow/red)
- [ ] Displays used/limit values and percentage
- [ ] Shows reset time when available
- [ ] Handles API errors gracefully with retry backoff

### F3: Menu Bar Interface

**Description**: Native macOS menu bar popover with quota overview

**Components**:
- Header with app name and mode selector
- Account list with quota progress bars
- Refresh/Rescan action buttons
- Last refresh timestamp
- Settings access
- Quit button

**Acceptance Criteria**:
- [ ] Menu bar icon always visible
- [ ] Popover opens on click
- [ ] Shows loading state during refresh
- [ ] Scrollable account list for many accounts

### F4: Notifications

**Description**: macOS system notifications for quota alerts

| Alert Type | Threshold | Throttle |
|------------|-----------|----------|
| Warning | 80% usage | 30 minutes |
| Critical | 95% usage | 10 minutes |
| Failover | On switch | 1 minute |

**Acceptance Criteria**:
- [ ] Requests notification permission on first alert
- [ ] Respects user's notification preferences
- [ ] Throttles to prevent alert fatigue
- [ ] Gracefully degrades if notifications unavailable

### F5: Operating Modes

#### Monitor Mode (Default)
- Quota monitoring only
- No external dependencies
- Minimal resource usage

#### Full Mode
- All Monitor features plus:
- CLIProxyAPI integration (localhost:8080)
- Proxy status display
- Route switching between providers
- Automatic failover on quota exceeded

**Acceptance Criteria**:
- [ ] Mode persists across app restarts
- [ ] Mode switchable via Settings
- [ ] Proxy features hidden in Monitor mode

### F6: Failover (Full Mode Only)

**Description**: Automatic provider switching when quota exceeded

**Logic**:
1. Monitor quota levels across providers
2. When active provider exceeds critical threshold
3. Find next available provider with quota
4. Switch route via CLIProxyAPI
5. Log failover event
6. Send notification

**Acceptance Criteria**:
- [ ] Configurable warning/critical thresholds
- [ ] Failover event history viewable in Settings
- [ ] Prevents rapid switching (backoff)

---

## Technical Requirements

### Platform
- **OS**: macOS 14.0 (Sonoma) or later
- **Language**: Swift 5.9+
- **UI Framework**: SwiftUI
- **Build System**: Swift Package Manager

### Architecture
- **Pattern**: MVVM
- **Concurrency**: Swift async/await, actors
- **State Management**: ObservableObject + @Published

### Performance
- **Memory**: < 50MB typical usage
- **CPU**: Minimal (event-driven refresh)
- **Network**: Only quota API calls + optional proxy

### Security
- OAuth tokens read from disk, held in memory only
- No token logging or persistence
- No network calls with credentials in URL

---

## Non-Goals (Out of Scope)

1. Manual account entry (discovery only)
2. Cloud sync across devices
3. Windows/Linux versions
4. Chat interface or prompt management
5. Billing/payment features

---

## Success Metrics

| Metric | Target |
|--------|--------|
| Launch time | < 2 seconds |
| Quota refresh | < 5 seconds per provider |
| Memory usage | < 100MB |
| Crash-free sessions | > 99% |

---

## Roadmap

### v1.0 (Current)
- [x] Account discovery (4 providers)
- [x] Quota monitoring
- [x] Menu bar UI
- [x] Notifications
- [x] Monitor/Full modes
- [x] CLIProxyAPI integration
- [x] Failover logic

### v1.1 (Planned)
- [ ] Additional providers (Cursor, Copilot)
- [ ] Custom refresh intervals
- [ ] Quota history graphs
- [ ] Keyboard shortcuts

### v2.0 (Future)
- [ ] Native Xcode project (for App Store)
- [ ] Sparkle auto-updates
- [ ] Multi-language support
- [ ] Team/organization features
