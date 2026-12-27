import AppKit
@main struct BrowserScriptSmoke {
 @MainActor static func main() async throws {
  _ = NSApplication.shared
  // The main thread keeps running while a script is busy. A blocked one would tick once at most;
  // a loaded machine ticks far less often than every 20 ms.
  var ticks = 0
  let ticker = Task { while !Task.isCancelled { ticks += 1;try? await Task.sleep(for:.milliseconds(20)) } }
  let started = ContinuousClock.now
  let delayed = try await BrowserScript.run("delay 1\nreturn {12, \"a\\\"b\"}")
  ticker.cancel()
  precondition(started.duration(to:.now) > .milliseconds(500) && ticks > 4,"main thread blocked: \(ticks)")
  precondition(delayed.map(\.literal) == ["12","\"a\\\"b\""],"\(delayed)")
  do { _ = try await BrowserScript.run("error \"broken\" number 42");preconditionFailure("missing error") }
  catch let failure as BrowserScript.Failure { precondition(failure.number == 42 && failure.message.contains("broken")) }

  // Compile against each installed browser's scripting dictionary. Nothing is sent to it.
  for (name,id) in [("Safari","com.apple.Safari"),("Google Chrome","com.google.Chrome")] {
   guard NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) != nil else { print("SKIP \(name) is not installed");continue }
   let tab = BrowserScript.Tab(window:"7",index:2)
   for source in [BrowserScript.javaScript("'x\\n\"y\"'",browser:name,tab:nil)!,BrowserScript.javaScript("1",browser:name,tab:tab)!,
                  BrowserScript.currentTab(name),BrowserScript.tabCount(name,window:"7")] {
    var error:NSDictionary?
    let compiled = NSAppleScript(source:BrowserScript.bounded(source,timeout:3))?.compileAndReturnError(&error) == true
    precondition(compiled,"\(source): \(String(describing:error))")
   }
   print("PASS \(name) scripts compile")
  }
  print("PASS background scripts, values and errors")
 }
}
