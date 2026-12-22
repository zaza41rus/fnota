import Foundation
@main struct UtilitiesSmoke {
 static func main() throws {
  precondition(KeyMapping.convert("ghbdtn") == "привет")
  precondition(KeyMapping.convert("Руддщ") == "Hello")
  precondition(KeyMapping.convert("1234") == "1234")
  print("PASS English/Russian mapping, case and digits")
  let data=Data(#"{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":48,"windowDurationMins":300,"resetsAt":5000},"secondary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":10000}}}}"#.utf8)
  let decoded = try JSONDecoder().decode(RateLimitsEnvelope.self,from:data)
  let snapshot = try UsageSnapshot(result:decoded.result!)
  precondition(snapshot.fiveHour?.remainingPercent == 52 && snapshot.statusItemWindow?.remainingPercent == 0)
  precondition(snapshot.statusItemWindow?.resetsAt == 10000)
  print("PASS Codex remaining percent, weekly exhaustion, reset selection")
 }
}
