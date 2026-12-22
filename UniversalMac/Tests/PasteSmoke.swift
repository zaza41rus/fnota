import AppKit
@main struct PasteSmoke {
 @MainActor static func main() async throws {
  _ = NSApplication.shared
  let original = NSWorkspace.shared.frontmostApplication
  defer { original?.activate() }
  let p = Process()
  p.executableURL = URL(fileURLWithPath:"dist.noindex/DictationFixture.app/Contents/MacOS/Fixture")
  p.arguments = Array(CommandLine.arguments.dropFirst())
  let background = Process()
  let external = CommandLine.arguments.contains("external")
  if external {
   background.executableURL = p.executableURL
   background.arguments = ["background","menu"]
   try background.run()
   try await Task.sleep(for:.milliseconds(750))
  }
  defer { if background.isRunning { background.terminate() } }
  try p.run()
  defer { if p.isRunning { p.terminate() } }
  try await Task.sleep(for:.seconds(1))
  let bridge = SelectionBridge()
  await bridge.prepareDictationTarget(live:true)
  let allowed = external ? [p.processIdentifier,background.processIdentifier] : [p.processIdentifier]
  print("external",external,"front",NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,"panel",p.processIdentifier,"under",background.processIdentifier)
  var confirmed = 0
  for (i,word) in ["Проверка","ввода","текста"].enumerated() {
   if i == 1 && CommandLine.arguments.contains("switch") { try await Task.sleep(for:.milliseconds(800)) }
   guard allowed.contains(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
         allowed.contains((Mirror(reflecting:bridge).children.first(where:{$0.label=="pid"})?.value as? pid_t) ?? 0) else { print("fixture not focused");exit(3) }
   let status = await bridge.insertLiveDictation(word,continuation:i>0)
   if case .inserted = status { confirmed += 1 }
   print(i,status,bridge.failureReason)
  }
  p.waitUntilExit()
  print("fixture result",p.terminationStatus)
  if external && !background.isRunning { print("background status",background.terminationStatus);exit(4) }
  guard confirmed == (CommandLine.arguments.contains("switch") ? 1 : 3),p.terminationStatus == 0 else { exit(1) }
 }
}
