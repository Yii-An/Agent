import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gear") }
            AccountsSettingsView()
                .tabItem { Label("Accounts", systemImage: "person.2") }
            ProxySettingsView()
                .tabItem { Label("Proxy", systemImage: "network") }
            AlertsSettingsView()
                .tabItem { Label("Alerts", systemImage: "bell.badge") }
        }
        .padding(12)
        .frame(width: 520, height: 360)
    }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Picker("Mode", selection: $appState.mode) {
                ForEach(AppMode.allCases) { mode in
                    Text("\(mode.title) — \(mode.subtitle)").tag(mode)
                }
            }
            Text("Monitor 模式只做配额监控；Full 模式启用代理与故障转移。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AccountsSettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Accounts are discovered from local CLI configs (S2).")
                .font(.caption)
                .foregroundStyle(.secondary)
            List(appState.accounts) { account in
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.label)
                    Text(account.provider.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ProxySettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var environment: AppEnvironment

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CLIProxyAPI (Full 模式) 用于路由切换与故障转移。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if appState.mode != .full {
                ContentUnavailableView {
                    Label("Full 模式未启用", systemImage: "lock")
                } description: {
                    Text("切换到 Full 模式后可在此控制代理。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    Section("Status") {
                        HStack {
                            Text("Running")
                            Spacer()
                            Text(appState.isProxyRunning ? "Yes" : "No")
                                .foregroundStyle(appState.isProxyRunning ? .green : .secondary)
                        }

                        if let active = appState.proxyStatus?.activeProvider, !active.isEmpty {
                            HStack {
                                Text("Active Provider")
                                Spacer()
                                Text(active)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if let error = appState.proxyErrorMessage, !error.isEmpty {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }

                    Section("Controls") {
                        HStack {
                            if appState.isProxyRunning {
                                Button("Stop") { appState.requestProxyStop(using: environment.proxyService) }
                            } else {
                                Button("Start") { appState.requestProxyStart(using: environment.proxyService) }
                            }

                            Button("Check") { appState.requestProxyStatusRefresh(using: environment.proxyService) }
                                .disabled(appState.isRefreshingProxyStatus)
                        }

                        if let providers = appState.proxyStatus?.availableProviders, !providers.isEmpty {
                            Picker("Route", selection: proxyProviderSelection(providers: providers)) {
                                ForEach(providers, id: \.self) { provider in
                                    Text(provider).tag(provider)
                                }
                            }
                        } else {
                            Text("Providers list is empty. Ensure CLIProxyAPI exposes `/providers`.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Environment") {
                        Text("Base URL: `FLUX_CLIPROXYAPI_BASE_URL` (default http://127.0.0.1:8080)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Auth: `FLUX_CLIPROXYAPI_MANAGEMENT_KEY` (optional)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task {
            if appState.mode == .full {
                appState.startProxyMonitoringIfNeeded(using: environment.proxyService)
                appState.requestProxyStatusRefresh(using: environment.proxyService)
            }
        }
    }

    private func proxyProviderSelection(providers: [String]) -> Binding<String> {
        Binding<String>(
            get: {
                if let selected = appState.proxySelectedProvider, !selected.isEmpty {
                    return selected
                }
                if let active = appState.proxyStatus?.activeProvider, !active.isEmpty {
                    return active
                }
                return providers.first ?? ""
            },
            set: { newValue in
                appState.requestProxyRouteSwitch(to: newValue, using: environment.proxyService)
            }
        )
    }
}

private struct AlertsSettingsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Section("Thresholds") {
                    thresholdRow(
                        title: "Warning",
                        value: $appState.failoverWarningThreshold,
                        help: "达到该阈值时发送告警通知（默认 80%）。"
                    )
                    thresholdRow(
                        title: "Critical",
                        value: $appState.failoverCriticalThreshold,
                        help: "达到该阈值时发送严重告警；Full 模式下可能触发自动切换（默认 95%）。"
                    )

                    HStack {
                        Button("Reset Defaults") {
                            appState.failoverWarningThreshold = 0.80
                            appState.failoverCriticalThreshold = 0.95
                        }
                        Spacer()
                        Text("Failover 仅在 Full 模式生效，且需要代理运行。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            HStack {
                Text("Failover History")
                    .font(.subheadline)
                Spacer()
                Button("Clear") { appState.clearFailoverEvents() }
                    .disabled(appState.failoverEvents.isEmpty)
            }

            if appState.failoverEvents.isEmpty {
                ContentUnavailableView {
                    Label("No Events", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("自动切换或失败会记录在这里。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(appState.failoverEvents) { event in
                    FailoverEventRow(event: event)
                }
            }
        }
    }

    private func thresholdRow(title: String, value: Binding<Double>, help: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: 0...1, step: 0.01)
            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct FailoverEventRow: View {
    let event: FailoverEvent

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: event.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(event.success ? .green : .red)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(routeText)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer()
                    Text(event.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(event.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var routeText: String {
        let from = event.fromProvider ?? "Unknown"
        let to = event.toProvider ?? "—"
        return "\(from) → \(to)"
    }
}
