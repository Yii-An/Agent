import SwiftUI
import AppKit

struct MenuBarContentView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var environment: AppEnvironment

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            accountsSection
            if appState.mode == .full {
                Divider()
                proxySection
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 360)
        .task {
            if appState.mode == .full {
                appState.startProxyMonitoringIfNeeded(using: environment.proxyService)
                appState.requestProxyStatusRefresh(using: environment.proxyService)
            }
        }
        .onChange(of: appState.mode) { _, newMode in
            if newMode == .full {
                appState.startProxyMonitoringIfNeeded(using: environment.proxyService)
                appState.requestProxyStatusRefresh(using: environment.proxyService)
            } else {
                appState.stopProxyMonitoring()
            }
        }
    }
}

private extension MenuBarContentView {
    var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Flux", systemImage: "bolt.fill")
                    .font(.headline)

                Spacer()

                if appState.isRefreshingQuotas {
                    ProgressView()
                        .controlSize(.small)
                        .help("Refreshing quotas…")
                }
            }

            Picker("Mode", selection: $appState.mode) {
                ForEach(AppMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(appState.mode.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var accountsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Accounts")
                    .font(.subheadline)
                Spacer()

                if appState.isScanningAccounts {
                    Text("Scanning…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("\(activeAccounts.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if activeAccounts.isEmpty {
                ContentUnavailableView {
                    Label("No Accounts", systemImage: "person.crop.circle.badge.exclamationmark")
                } description: {
                    Text("Flux discovers accounts by scanning local CLI configs.")
                } actions: {
                    Button {
                        Task {
                            await appState.rescanAndRefresh(
                                configService: environment.configScanService,
                                quotaService: environment.quotaService
                            )
                        }
                    } label: {
                        Label("Rescan Accounts", systemImage: "magnifyingglass")
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(activeAccounts) { account in
                            AccountRowView(
                                account: account,
                                quota: appState.quotaByAccount[account.id],
                                errorMessage: appState.quotaErrorByAccount[account.id]
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 300)
            }
        }
    }

    var proxySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Proxy")
                    .font(.subheadline)
                Spacer()
                proxyStatusPill
            }

            if let error = appState.proxyErrorMessage, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }

            HStack(spacing: 10) {
                if appState.isProxyRunning {
                    Button {
                        appState.requestProxyStop(using: environment.proxyService)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                } else {
                    Button {
                        appState.requestProxyStart(using: environment.proxyService)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                }

                Button {
                    appState.requestProxyStatusRefresh(using: environment.proxyService)
                } label: {
                    Label("Check", systemImage: "waveform.path.ecg")
                }

                Spacer()

                if !proxyProviders.isEmpty {
                    Picker("Active Provider", selection: proxyProviderSelection) {
                        ForEach(proxyProviders, id: \.self) { provider in
                            Text(provider).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 170, alignment: .trailing)
                } else {
                    Text("No providers")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
            .disabled(appState.isRefreshingProxyStatus)

            HStack {
                Text(proxyLastCheckedText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if let active = appState.proxyStatus?.activeProvider, !active.isEmpty {
                    Text("Active: \(active)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    appState.requestManualQuotaRefresh(using: environment.quotaService)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isRefreshingQuotas)

                Button {
                    Task {
                        await appState.rescanAndRefresh(
                            configService: environment.configScanService,
                            quotaService: environment.quotaService
                        )
                    }
                } label: {
                    Label("Rescan", systemImage: "magnifyingglass")
                }
                .disabled(appState.isScanningAccounts)

                Spacer()

                Button("Settings…") {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            .controlSize(.small)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(lastRefreshText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                if let message = appState.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Button("Quit Flux") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
            .controlSize(.small)
        }
    }

    var lastRefreshText: String {
        guard let last = appState.lastRefreshAt else { return "Last refresh: —" }
        return "Last refresh: \(last.formatted(date: .omitted, time: .shortened))"
    }

    var proxyLastCheckedText: String {
        guard let last = appState.proxyStatus?.lastCheckedAt else { return "Proxy checked: —" }
        return "Proxy checked: \(last.formatted(date: .omitted, time: .shortened))"
    }

    var proxyProviders: [String] {
        appState.proxyStatus?.availableProviders ?? []
    }

    var proxyProviderSelection: Binding<String> {
        Binding<String>(
            get: {
                if let selected = appState.proxySelectedProvider, !selected.isEmpty {
                    return selected
                }
                if let active = appState.proxyStatus?.activeProvider, !active.isEmpty {
                    return active
                }
                return proxyProviders.first ?? ""
            },
            set: { newValue in
                appState.requestProxyRouteSwitch(to: newValue, using: environment.proxyService)
            }
        )
    }

    var proxyStatusPill: some View {
        let isRunning = appState.proxyStatus?.isRunning == true
        let hasError = (appState.proxyErrorMessage?.isEmpty == false)

        let color: Color = {
            if hasError { return .red }
            return isRunning ? .green : .secondary
        }()

        let text: String = {
            if hasError { return "Error" }
            return isRunning ? "Running" : "Stopped"
        }()

        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Proxy status")
        .accessibilityValue(text)
    }

    var activeAccounts: [Account] {
        appState.accounts
            .filter { $0.isActive }
            .sorted { lhs, rhs in
                if lhs.provider.displayName != rhs.provider.displayName {
                    return lhs.provider.displayName < rhs.provider.displayName
                }
                return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
            }
    }
}
