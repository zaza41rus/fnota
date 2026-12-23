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

    @ObservationIgnored private var observers:[NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification].map { name in
            center.addObserver(forName:name,object:nil,queue:.main) { [weak self] event in
                guard event.name == NSWorkspace.didWakeNotification ||
                    (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.openai.codex" else { return }
                Task { @MainActor in self?.update() }
            }
        }
        update()
    }

    func menuWillOpen() {
        if refreshFailed { nextRefresh = .distantPast }
        update()
    }

    private func schedule() {
        timer?.invalidate()

        let date = Date()
        // Launch notifications can arrive before the app is discoverable at login.
        var fire = isRunning ? nextRefresh : date.addingTimeInterval(60)
        // The status item displays whole minutes for exhausted windows.
        if let window = snapshot?.statusItemWindow, window.usedPercent >= 100,
           let reset = window.resetDate, reset > date {
            let seconds = reset.timeIntervalSince(date)
            fire = min(fire,reset.addingTimeInterval(-60 * (ceil(seconds / 60) - 1)))
        }
        let timer = Timer(fire:max(fire,date.addingTimeInterval(0.1)),interval:0,repeats:false) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        timer.tolerance = isRunning ? 0 : 5
        RunLoop.main.add(timer,forMode:.common)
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
        guard let app else { schedule(); return }

        now = Date()
        guard request == nil else { return }
        guard now >= nextRefresh else { schedule(); return }
        let url = app.bundleURL
        request = Task {
            defer { if !Task.isCancelled { request = nil; now = Date(); schedule() } }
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
