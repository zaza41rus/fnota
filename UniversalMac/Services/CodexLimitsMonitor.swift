import AppKit
import Observation

@MainActor
@Observable
final class CodexLimitsMonitor {
    private(set) var isRunning = false
    private(set) var snapshot: UsageSnapshot?
    private(set) var refreshFailed = false
    private(set) var now = Date()

    @ObservationIgnored private let client = CodexAppServerClient()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var processID: pid_t?
    @ObservationIgnored private var nextRefresh = Date.distantPast

    func start() {
        update()
        timer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        nextRefresh = .distantPast
        update()
    }

    private func update() {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .first { !$0.isTerminated }
        if processID != app?.processIdentifier {
            processID = app?.processIdentifier
            request?.cancel()
            request = nil
            snapshot = nil
            refreshFailed = false
            nextRefresh = .distantPast
            isRunning = app != nil
        }
        guard let app else { return }

        now = Date()
        guard request == nil, now >= nextRefresh else { return }
        let url = app.bundleURL
        request = Task {
            defer { if !Task.isCancelled { request = nil } }
            do {
                let latest = try await client.fetchRateLimits(appURL: url)
                guard !Task.isCancelled else { return }
                snapshot = latest
                refreshFailed = false
                let fetchedAt = Date()
                nextRefresh = latest.windows.compactMap(\.resetDate)
                    .filter { $0 > fetchedAt }
                    .reduce(fetchedAt.addingTimeInterval(60), min)
            } catch {
                guard !Task.isCancelled else { return }
                refreshFailed = true
                nextRefresh = Date().addingTimeInterval(60)
            }
        }
    }
}
