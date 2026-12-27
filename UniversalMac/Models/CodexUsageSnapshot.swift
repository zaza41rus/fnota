import Foundation

struct UsageWindow: Codable, Equatable, Sendable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: TimeInterval?

    var remainingPercent: Int {
        usedPercent >= 100 ? 0 : Int(max(1, min(100, (100 - usedPercent).rounded())))
    }

    var resetDate: Date? {
        resetsAt.map(Date.init(timeIntervalSince1970:))
    }
}

struct RateLimitBucket: Codable, Equatable, Sendable {
    let limitId: String?
    let primary: UsageWindow?
    let secondary: UsageWindow?
}

struct ResetCreditsSummary: Codable, Equatable, Sendable {
    let availableCount: Int
    let credits: [ResetCredit]?
}

struct ResetCredit: Codable, Equatable, Sendable {
    let status: String
    let expiresAt: TimeInterval?
}

struct RateLimitsResult: Codable, Equatable, Sendable {
    let rateLimits: RateLimitBucket?
    let rateLimitsByLimitId: [String: RateLimitBucket]?
    let rateLimitResetCredits: ResetCreditsSummary?

    var codexBucket: RateLimitBucket? {
        rateLimitsByLimitId?["codex"] ?? rateLimits
    }
}

struct RPCErrorPayload: Codable, Error, Equatable, Sendable {
    let code: Int
    let message: String
}

struct RateLimitsEnvelope: Codable, Sendable {
    let id: Int?
    let result: RateLimitsResult?
    let error: RPCErrorPayload?
}

struct UsageSnapshot: Equatable, Sendable {
    let fiveHour: UsageWindow?
    let weekly: UsageWindow?
    let resetCredits: ResetCreditsSummary?

    var windows: [UsageWindow] { [fiveHour, weekly].compactMap { $0 } }

    var statusItemWindow: UsageWindow? {
        // All exhausted windows must reset before usage can resume.
        windows.filter { $0.usedPercent >= 100 }
            .max { ($0.resetDate ?? .distantFuture) < ($1.resetDate ?? .distantFuture) }
            ?? fiveHour ?? weekly
    }

    init(fiveHour: UsageWindow?, weekly: UsageWindow?) {
        self.fiveHour = fiveHour
        self.weekly = weekly
        resetCredits = nil
    }

    init(result: RateLimitsResult) throws {
        guard let bucket = result.codexBucket else { throw UsageDataError.missingCodexLimit }
        let windows = [bucket.primary, bucket.secondary].compactMap { $0 }
        fiveHour = windows.first { $0.windowDurationMins == 300 }
        weekly = windows.first { $0.windowDurationMins == 10_080 }
        guard fiveHour != nil || weekly != nil else { throw UsageDataError.missingCodexLimit }
        resetCredits = result.rateLimitResetCredits
    }
}

enum UsageDataError: Error {
    case missingCodexLimit
}
