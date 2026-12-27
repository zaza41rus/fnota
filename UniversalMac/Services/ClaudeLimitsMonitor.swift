import AppKit
import Observation

/// Limits appear only while Claude Code is installed and signed in with a subscription.
@MainActor
@Observable
final class ClaudeLimitsMonitor {
    private(set) var snapshot: UsageSnapshot?
    private(set) var now = Date()

    // Anthropic rate-limits the usage endpoint, so poll less often than Codex.
    @ObservationIgnored private let interval: TimeInterval = 300
    @ObservationIgnored private let client = ClaudeUsageClient()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var nextRefresh = Date.distantPast
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    func start() {
        guard timer == nil else { return }
        // The tick also keeps countdowns current and notices a new installation.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        update()
    }

    func menuWillOpen() {
        if Date().timeIntervalSince(lastAttempt) >= 60 { nextRefresh = .distantPast }
        update()
    }

    private func update() {
        now = Date()
        guard let executable = ClaudeUsageClient.locateClaude() else {
            request?.cancel()
            request = nil
            snapshot = nil
            nextRefresh = .distantPast
            return
        }
        guard request == nil, now >= nextRefresh else { return }
        lastAttempt = now
        request = Task {
            defer { if !Task.isCancelled { request = nil; now = Date() } }
            do {
                let latest = try await client.fetch(executable: executable)
                guard !Task.isCancelled else { return }
                snapshot = latest
                let fetchedAt = Date()
                nextRefresh = latest.windows.compactMap(\.resetDate)
                    .filter { $0 > fetchedAt }
                    .reduce(fetchedAt.addingTimeInterval(interval), min)
            } catch {
                guard !Task.isCancelled else { return }
                // Keep the last values through a temporary failure.
                if case ClaudeUsageClient.ClientError.noPlanReport = error { snapshot = nil }
                nextRefresh = Date().addingTimeInterval(interval)
            }
        }
    }
}
