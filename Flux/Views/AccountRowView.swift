import SwiftUI

struct AccountRowView: View {
    let account: Account
    let quota: QuotaSnapshot?
    let errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            QuotaProgressView(
                used: quota?.used ?? 0,
                limit: quota?.limit ?? 0,
                resetAt: quota?.resetAt,
                isError: errorMessage != nil
            )

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private extension AccountRowView {
    var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: providerSymbolName)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(providerColor)
                .frame(width: 18)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.label)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(account.provider.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    statusDot
                    Text(quotaSummaryText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if let percentText {
                    Text(percentText)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(statusColor)
                } else {
                    Text("—")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var percentText: String? {
        guard errorMessage == nil, let quota, quota.limit > 0 else { return nil }
        return quota.usagePercent.formatted(.percent.precision(.fractionLength(0)))
    }

    var quotaSummaryText: String {
        guard errorMessage == nil, let quota, quota.limit > 0 else { return "Unavailable" }
        return "\(quota.used)/\(quota.limit)"
    }

    var statusDot: some View {
        Circle()
            .fill(statusColor)
            .frame(width: 8, height: 8)
            .overlay(
                Circle()
                    .stroke(Color.black.opacity(0.12), lineWidth: 1)
            )
            .accessibilityHidden(true)
    }

    var statusColor: Color {
        if errorMessage != nil { return .red }
        guard let quota, quota.limit > 0 else { return .secondary }

        switch quota.usagePercent {
        case ..<0.5:
            return .green
        case ..<0.8:
            return .yellow
        default:
            return .red
        }
    }

    var providerSymbolName: String {
        switch account.provider {
        case .claude:
            return "sparkles"
        case .codex:
            return "terminal"
        case .gemini:
            return "moon.stars"
        case .opencode:
            return "chevron.left.slash.chevron.right"
        }
    }

    var providerColor: Color {
        switch account.provider {
        case .claude:
            return .purple
        case .codex:
            return .blue
        case .gemini:
            return .indigo
        case .opencode:
            return .teal
        }
    }
}

