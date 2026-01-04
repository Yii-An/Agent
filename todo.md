# Flux

## Objective
- Goal: 开发 Flux - macOS 原生菜单栏应用，自动扫描本地 CLI 配置发现账户并监控配额，Full 模式可选集成 CLIProxyAPI 实现代理与故障转移
- Non-goals: 不提供手动添加账户；不做云端同步、跨平台版本；不做聊天客户端、提示词管理等非监控功能
- Done when: Monitor 模式可独立运行并显示配额，Full 模式支持 CLIProxyAPI 集成与故障转移

## Steps
- [x] S1: 项目骨架与架构 - SPM 结构、MenuBarExtra 入口、MVVM 分层、模式切换
- [x] S2: 本地配置扫描 - 读取 ~/.claude, ~/.codex, ~/.gemini, ~/.opencode 并归一化
- [x] S3: 配额检测引擎 - Provider 适配层、API 客户端、刷新机制、快照缓存
- [x] S4: 菜单栏与设置 UI - 账户列表、配额展示、刷新状态、模式配置
- [x] S5: CLIProxyAPI 集成 - 代理控制、路由切换（Full 模式）
- [x] S6: 故障转移与通知 - 自动切换、阈值告警、系统通知

## Substeps
- [x] S3.1: QuotaService 核心架构 - Protocol、Error、HTTPClient、CredentialResolver
- [x] S3.2: ClaudeQuotaClient - Claude API 配额拉取实现
- [x] S3.3: CodexQuotaClient - Codex API 配额拉取实现
- [x] S3.4: GeminiQuotaClient + OpenCodeQuotaClient - 剩余 provider 实现
- [x] S3.5: AppState 配额刷新调度 - 定时/手动刷新、退避逻辑、UI 集成

## Final Done
- Monitor 模式独立运行：扫描账户、拉取配额、菜单栏显示状态
- 刷新机制稳定：手动/定时刷新、失败退避、快照缓存
- Full 模式可选：CLIProxyAPI 集成、故障转移、事件记录
