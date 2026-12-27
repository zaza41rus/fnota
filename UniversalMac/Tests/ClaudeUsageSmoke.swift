import Foundation
@main struct ClaudeUsageSmoke {
 static func parse(_ json:String)->ClaudeUsageLine? { try? JSONDecoder().decode(ClaudeUsageLine.self,from:Data(json.utf8)) }
 static func main() {
  let full = parse(#"{"type":"assistant","message":{"content":[]},"usage_report":{"session":{"total_cost_usd":0},"rate_limits":{"limits":[{"kind":"session","group":"session","percent":28,"resets_at":"2026-12-27T15:00:00.123456+00:00","severity":"normal","is_active":true},{"kind":"weekly_scoped","group":"weekly","percent":99,"resets_at":null},{"kind":"weekly_all","group":"weekly","percent":55.4,"resets_at":"2026-12-30T15:00:00Z"}]}}}"#)
  let snapshot = full?.usage_report?.snapshot
  precondition(snapshot?.fiveHour?.remainingPercent == 72)
  precondition(snapshot?.fiveHour?.resetsAt == 1_798_383_600,"fractional seconds and offset")
  precondition(snapshot?.weekly?.remainingPercent == 45,"model-specific rows must not replace the weekly limit")
  precondition(snapshot?.statusItemWindow == snapshot?.fiveHour)
  let exhausted = parse(#"{"type":"assistant","usage_report":{"rate_limits":{"limits":[{"kind":"session","percent":0,"resets_at":null},{"kind":"weekly_all","percent":100,"resets_at":"2026-12-30T15:00:00Z"}]}}}"#)
  precondition(exhausted?.usage_report?.snapshot?.statusItemWindow?.windowDurationMins == 10_080)
  let unavailable = parse(#"{"type":"assistant","usage_report":{"rate_limits":null}}"#)
  precondition(unavailable?.usage_report != nil && unavailable?.usage_report?.snapshot == nil)
  precondition(parse(#"{"type":"assistant","usage_report":{"rate_limits":{"limits":[]}}}"#)?.usage_report?.snapshot == nil)
  let signedOut = parse(#"{"type":"result","subtype":"success","result":"Estimated cost: $0"}"#)
  precondition(signedOut?.type == "result" && signedOut?.usage_report == nil)
  // Optional: real `claude -p "/usage"` output, one JSON object per line.
  if CommandLine.arguments.count > 1,let text = try? String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8) {
   let lines = text.split(separator:"\n").map { parse(String($0)) }
   precondition(lines.allSatisfy { $0 != nil } && lines.contains { $0?.type == "result" })
  }
  print("PASS: Claude limits, scoped rows, exhausted, unavailable and signed-out reports")
 }
}
