import AppKit
@main struct CodexMonitorSmoke {
 @MainActor static func main() async throws {
  _ = NSApplication.shared
  let monitor=CodexLimitsMonitor()
  monitor.start()
  for _ in 0..<75 {
   if monitor.snapshot != nil || monitor.refreshFailed { break }
   try await Task.sleep(for:.milliseconds(200))
  }
  guard monitor.snapshot != nil else { print("No snapshot",monitor.isRunning,monitor.refreshFailed); exit(1) }
  print("PASS Codex running, rate limits received")
 }
}
