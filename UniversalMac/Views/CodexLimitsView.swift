import SwiftUI

struct CodexLimitsView: View {
    let monitor: CodexLimitsMonitor
    let closePopover: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    var body: some View {
        let fiveHour = currentWindow(monitor.snapshot?.fiveHour)
        let weekly = currentWindow(monitor.snapshot?.weekly)
        let resets = monitor.snapshot?.resetCredits
        let count = max(0, resets?.availableCount ?? 0)
        let expiry = count > 0 ? nextExpiry(resets?.credits) : nil
        return Button {
            guard let url = URL(string: "https://chatgpt.com/settings/usage") else { return }
            closePopover()
            openURL(url)
        } label: {
            HStack(alignment: .center) {
                Text("Codex limits").offset(y: -1)
                Spacer()
                CodexLimitRing(
                    fiveHour: fiveHour?.remainingPercent,
                    weekly: weekly?.remainingPercent,
                    fiveHourTimer: countdown(to: fiveHour?.resetDate, width: .narrow) ?? "—",
                    weeklyTimer: countdown(to: weekly?.resetDate, width: .narrow) ?? "—",
                    resetCount: count,
                    expiryRows: expiryRows(for: expiry)
                )
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .accessibilityLabel(Text("Codex limits"))
        .accessibilityValue(Text(verbatim: [
            spokenLimit("5 hours", window: fiveHour),
            spokenLimit("Week", window: weekly),
            count > 0 ? "\(L("Available resets")) \(count.formatted(.number.locale(locale)))" : nil,
            countdown(to: expiry, width: .wide).map { String(format: L("Expires in %@"), $0) }
        ].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityHint(Text("Opens ChatGPT Usage in your browser"))
    }

    private func nextExpiry(_ credits: [ResetCredit]?) -> Date? {
        credits?.filter { $0.status == "available" }
            .compactMap(\.expiresAt)
            .map(Date.init(timeIntervalSince1970:))
            .filter { $0 > monitor.now }
            .min()
    }

    private func countdown(to date: Date?, width: Duration.UnitsFormatStyle.UnitWidth) -> String? {
        guard let date, date > monitor.now else { return nil }
        let minutes = ceil(date.timeIntervalSince(monitor.now) / 60)
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.days, .hours, .minutes], width: width, maximumUnitCount: 2).locale(locale)
        )
    }

    private func expiryRows(for date: Date?) -> [String] {
        guard let date, date > monitor.now else { return [] }
        let seconds = date.timeIntervalSince(monitor.now)
        let hours = Int(seconds / 3_600)
        let days = hours / 24
        let hourText = Duration.seconds((hours % 24) * 3_600)
            .formatted(.units(allowed: [.hours], width: .narrow).locale(locale))
        if days > 0 {
            let dayText = Duration.seconds(days * 86_400)
                .formatted(.units(allowed: [.days], width: .narrow).locale(locale))
            return [dayText, hourText]
        }
        if hours > 0 { return [hourText] }
        let minutes = Int(ceil(seconds / 60))
        return [Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .narrow).locale(locale))]
    }

    private func spokenLimit(_ title: String, window: UsageWindow?) -> String {
        let remaining = window.map { String(format: L("%lld%% left"), Int64($0.remainingPercent)) } ?? L("Unavailable")
        let reset = countdown(to: window?.resetDate, width: .wide).map { String(format: L("resets in %@"), $0) }
        return [L(title), remaining, reset].compactMap { $0 }.joined(separator: ", ")
    }

    private func currentWindow(_ window: UsageWindow?) -> UsageWindow? {
        guard let window, window.resetDate.map({ $0 <= monitor.now }) != true else { return nil }
        return window
    }
}

private struct CodexLimitRing: View {
    let fiveHour: Int?
    let weekly: Int?
    let fiveHourTimer: String
    let weeklyTimer: String
    let resetCount: Int
    let expiryRows: [String]
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let size: CGFloat = 44
    private let radius: CGFloat = 20
    private var showingExpiry: Bool { hovered && !expiryRows.isEmpty }
    private var dotSpacing: Double { min(15, 100 / Double(max(1, resetCount - 1))) }
    private var gap: Double { resetCount == 0 ? 0 : min(116, Double(resetCount - 1) * dotSpacing + 24) }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 1) {
            GridRow(alignment: .firstTextBaseline) {
                number(fiveHour)
                Text(verbatim: fiveHourTimer).fixedSize().frame(height: 13)
            }
            GridRow(alignment: .firstTextBaseline) {
                number(weekly)
                Text(verbatim: weeklyTimer).fixedSize().frame(height: 13)
            }
        }
        .font(.system(size: 12, weight: .regular).monospacedDigit())
        .foregroundStyle(.primary)
        .frame(height: size)
        .overlay(alignment: .leading) { ring }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: showingExpiry)
    }

    private var ring: some View {
        ZStack {
            ZStack {
                let weeklyLength = 198 - gap
                let weeklyFill = weeklyLength * Double(weekly ?? 0) / 100
                arc(start: 222, sweep: 96, filled: 96 * Double(fiveHour ?? 0) / 100, percent: fiveHour)
                if resetCount == 0 {
                    arc(start: 189, sweep: -198, filled: weeklyFill, percent: weekly)
                } else {
                    let half = weeklyLength / 2
                    arc(start: 189, sweep: -half, filled: min(weeklyFill, half), percent: weekly)
                    arc(start: 90 - gap / 2, sweep: -half, filled: max(0, weeklyFill - half), percent: weekly)
                }
            }
            .opacity(showingExpiry ? 0.25 : 1)

            ForEach(0..<resetCount, id: \.self) { index in
                let angle = (90 + (Double(index) - Double(resetCount - 1) / 2) * dotSpacing) * .pi / 180
                let diameter = min(3.2, radius * dotSpacing * .pi / 180 * 0.7)
                Circle()
                    .fill(showingExpiry ? Color.primary : Color(nsColor: .secondaryLabelColor))
                    .frame(width: diameter, height: diameter)
                    .offset(x: radius * cos(angle), y: radius * sin(angle))
            }

            if showingExpiry {
                VStack(spacing: 1) {
                    ForEach(expiryRows, id: \.self) { row in
                        Text(verbatim: row).frame(height: 13)
                    }
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .fixedSize()
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onHover { hovered = $0 }
    }

    private func number(_ percent: Int?) -> some View {
        Text(verbatim: percent.map(String.init) ?? "—")
            .fontWeight(.medium)
            .frame(width: size, height: 13, alignment: .center)
            .opacity(showingExpiry ? 0 : 1)
    }

    private func arc(start: Double, sweep: Double, filled: Double, percent: Int?) -> some View {
        let warning = Color(nsColor: .systemRed)
        let fill = percent.map { $0 <= 25 } == true ? warning : Color(nsColor: .secondaryLabelColor)
        let stroke = StrokeStyle(lineWidth: 2.5, lineCap: .round)
        return ZStack {
            LimitArc(start: start, sweep: sweep, radius: radius)
                .stroke(percent == 0 ? warning.opacity(0.65) : Color.primary.opacity(0.16), style: stroke)
            if filled > 0 {
                LimitArc(start: start, sweep: sweep < 0 ? -filled : filled, radius: radius)
                    .stroke(fill, style: stroke)
            }
        }
    }
}

private struct LimitArc: Shape {
    let start: Double
    let sweep: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(start),
            endAngle: .degrees(start + sweep),
            clockwise: sweep < 0
        )
        return path
    }
}
