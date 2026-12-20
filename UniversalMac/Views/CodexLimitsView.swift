import SwiftUI

struct CodexLimitsView: View {
    let monitor: CodexLimitsMonitor
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex limits").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if let snapshot = monitor.snapshot {
                limitRow("5 hours", window: snapshot.fiveHour)
                limitRow("Week", window: snapshot.weekly)
                if let resets = snapshot.resetCredits {
                    resetCredits(resets)
                }
            } else if !monitor.refreshFailed {
                Text("Loading Codex limits…").foregroundStyle(.secondary)
            }
            if monitor.refreshFailed {
                HStack {
                    Text(monitor.snapshot == nil ? "Codex limits unavailable" : "Showing last known limits")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry", action: monitor.refresh)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func limitRow(_ title: String, window: UsageWindow?) -> some View {
        let current = window.flatMap { value in
            value.resetDate.map { $0 <= monitor.now } == true ? nil : value
        }
        return VStack(alignment: .leading, spacing: 5) {
            valueRow(
                title,
                value: current.map { "\($0.remainingPercent)%" } ?? "—",
                reset: current.map { resetDescription($0.resetDate) }
            )
            if let current {
                ProgressView(value: Double(current.remainingPercent), total: 100)
                    .progressViewStyle(.linear)
                    .tint(Color(nsColor: .secondaryLabelColor))
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                Text(window == nil ? "Unavailable" : "Awaiting updated limit")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func resetDescription(_ date: Date?) -> String {
        guard let date else { return L("Reset time unavailable") }
        if Calendar.current.isDate(date, inSameDayAs: monitor.now) {
            return String(format: L("Today, %@"), formatted(date, includeDate: false))
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(locale))
    }

    private func resetCredits(_ resets: ResetCreditsSummary) -> some View {
        let credits = resets.credits?.filter { $0.status == "available" } ?? []
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                guard let url = URL(string: "https://chatgpt.com/settings/usage") else { return }
                _ = SelectionBridge.dismissStatusPanels(NSApp.windows, keyWindow: NSApp.keyWindow)
                openURL(url)
            } label: {
                HStack(spacing: 8) {
                    Text("Available resets")
                    Image(systemName: "arrow.up.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Spacer()
                    Text(resets.availableCount, format: .number)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .font(.body)
                .foregroundStyle(.primary)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Opens ChatGPT Usage in your browser"))
            ForEach(Array(credits.enumerated()), id: \.offset) { _, credit in
                creditRow(credit)
            }
            if credits.count < resets.availableCount {
                Text("Some reset expiry dates are unavailable")
            }
        }
        .foregroundStyle(.secondary)
        .font(.callout)
    }

    private func valueRow(_ title: String, value: String, reset: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: L(title))
            Spacer(minLength: 4)
            if let reset {
                Text(verbatim: reset)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text(verbatim: String(format: L("Reset: %@"), reset)))
            }
            Text(verbatim: value).fontWeight(.semibold).monospacedDigit().fixedSize()
        }
        .font(.body)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
    }

    private func creditRow(_ credit: ResetCredit) -> some View {
        guard let timestamp = credit.expiresAt else {
            return Text("No expiry")
        }
        let date = Date(timeIntervalSince1970: timestamp)
        let remaining = date.timeIntervalSince(monitor.now)
        let dateText = formatted(date, includeDate: true)
        let text: String
        if remaining > 0 {
            let duration = Duration.seconds(remaining).formatted(
                .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2).locale(locale)
            )
            text = String(format: L("Expires %@ · %@ left"), dateText, duration)
        } else {
            text = String(format: L("Expired %@"), dateText)
        }
        return Text(verbatim: text).foregroundStyle(remaining < 72 * 3_600 ? Color(nsColor: .systemRed) : Color(nsColor: .secondaryLabelColor))
    }

    private func formatted(_ date: Date, includeDate: Bool) -> String {
        date.formatted(Date.FormatStyle(date: includeDate ? .abbreviated : .omitted, time: .shortened).locale(locale))
    }
}
