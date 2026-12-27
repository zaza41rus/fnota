import Foundation

/// One line of `claude -p "/usage" --output-format stream-json`.
/// Only `usage_report` is documented for reading plan limits; its shape is marked experimental.
struct ClaudeUsageLine: Decodable, Sendable {
    let type: String?
    let usage_report: ClaudeUsageReport?
}

struct ClaudeUsageReport: Decodable, Sendable {
    struct Limits: Decodable, Sendable {
        let limits: [Row]?
    }

    struct Row: Decodable, Sendable {
        let kind: String
        let percent: Double
        let resets_at: String?
    }

    let rate_limits: Limits?

    /// Nil when Claude Code could not read the plan's limits this time.
    var snapshot: UsageSnapshot? {
        guard let rows = rate_limits?.limits else { return nil }
        func window(_ kind: String, minutes: Int) -> UsageWindow? {
            rows.first { $0.kind == kind }.map {
                UsageWindow(usedPercent: $0.percent, windowDurationMins: minutes,
                            resetsAt: $0.resets_at.flatMap(Self.date)?.timeIntervalSince1970)
            }
        }
        let fiveHour = window("session", minutes: 300)
        let weekly = window("weekly_all", minutes: 10_080)
        guard fiveHour != nil || weekly != nil else { return nil }
        return UsageSnapshot(fiveHour: fiveHour, weekly: weekly)
    }

    private static func date(_ text: String) -> Date? {
        // The formatter accepts either no fraction or a fixed one; seconds are enough here.
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: whole)
    }
}
