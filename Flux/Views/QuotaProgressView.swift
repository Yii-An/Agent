import SwiftUI

struct QuotaProgressView: View {
    let used: Int
    let limit: Int
    let resetAt: Date?
    let isError: Bool

    init(used: Int, limit: Int, resetAt: Date?, isError: Bool = false) {
        self.used = max(0, used)
        self.limit = max(0, limit)
        self.resetAt = resetAt
        self.isError = isError
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(usageText)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer()

                Text(percentText)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(percentColor)
            }

            progressBar

            if let resetAt {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text("Resets \(resetAt, style: .relative)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}

private extension QuotaProgressView {
    var percent: Double {
        guard limit > 0 else { return 0 }
        return min(1, max(0, Double(used) / Double(limit)))
    }

    var usageText: String {
        guard limit > 0 else { return "— / —" }
        return "\(used) / \(limit)"
    }

    var percentText: String {
        guard limit > 0 else { return "—" }
        return percent.formatted(.percent.precision(.fractionLength(0)))
    }

    var percentColor: Color {
        if isError { return .red }
        if limit <= 0 { return .secondary }
        switch percent {
        case ..<0.5:
            return .green
        case ..<0.8:
            return .yellow
        default:
            return .red
        }
    }

    var progressBar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(1, max(0, percent))
            let fillWidth = width * clamped

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.08))

                if limit > 0 {
                    Capsule(style: .continuous)
                        .fill(fillGradient)
                        .frame(width: max(0, fillWidth))
                } else {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            }
        }
        .frame(height: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quota usage")
        .accessibilityValue(limit > 0 ? percentText : "Unavailable")
    }

    var fillGradient: LinearGradient {
        if isError {
            return LinearGradient(colors: [.red], startPoint: .leading, endPoint: .trailing)
        }
        return LinearGradient(
            stops: [
                .init(color: .green, location: 0.0),
                .init(color: .yellow, location: 0.5),
                .init(color: .red, location: 1.0)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

