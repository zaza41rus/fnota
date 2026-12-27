import AppKit

/// Runs AppleScript away from the main thread, one script at a time.
/// A busy browser must not hold up the keyboard event taps.
enum BrowserScript {
 struct Value:Sendable {
  let text:String
  let isInteger:Bool
  var literal:String { isInteger ? text : BrowserScript.quote(text) }
 }
 struct Failure:Error {
  let number:Int
  let message:String
  var timedOut:Bool { number == -1712 }
 }
 struct Tab:Equatable,Sendable { let window:String;var index:Int }
 private static let queue = DispatchQueue(label:"local.fnota.applescript",qos:.userInitiated)

 static func quote(_ text:String)->String {
  "\""+text.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"").replacingOccurrences(of:"\n",with:"\\n")+"\""
 }
 static func bounded(_ command:String,timeout:Int)->String { "with timeout of \(timeout) seconds\n\(command)\nend timeout" }
 static func javaScript(_ js:String,browser:String,tab:Tab?)->String? {
  switch browser {
  case "Safari":
   let target = tab.map { "tab \($0.index) of window id \($0.window)" } ?? "current tab of front window"
   return "tell application \"Safari\" to do JavaScript \(quote(js)) in \(target)"
  case "Google Chrome":
   let target = tab.map { "tab \($0.index) of window id \($0.window)" } ?? "active tab of front window"
   return "tell application \"Google Chrome\" to execute \(target) javascript \(quote(js))"
  default: return nil
  }
 }
 static func currentTab(_ browser:String)->String {
  let index = browser == "Safari" ? "index of current tab of front window" : "active tab index of front window"
  return "tell application \(quote(browser)) to get {id of front window, \(index)}"
 }
 static func tabCount(_ browser:String,window:String)->String {
  "tell application \(quote(browser)) to count tabs of window id \(window)"
 }

 static func run(_ source:String) async throws -> [Value] {
  try await withCheckedThrowingContinuation { continuation in
   queue.async {
    let result:Result<[Value],any Error> = autoreleasepool {
     var error:NSDictionary?
     guard let output = NSAppleScript(source:source)?.executeAndReturnError(&error),error == nil else {
      return .failure(Failure(number:error?[NSAppleScript.errorNumber] as? Int ?? 0,
                              message:String(describing:error?[NSAppleScript.errorMessage] ?? "AppleScript")))
     }
     func value(_ item:NSAppleEventDescriptor)->Value {
      Value(text:item.stringValue ?? "",isInteger:["long","comp","shor"].map(code).contains(item.descriptorType))
     }
     guard output.descriptorType == code("list") else { return .success([value(output)]) }
     return .success((0..<output.numberOfItems).compactMap { output.atIndex($0+1).map(value) })
    }
    continuation.resume(with:result)
   }
  }
 }
 private static func code(_ name:String)->DescType { name.utf8.reduce(0) { $0<<8 | DescType($1) } }
}

@MainActor final class BrowserTranslation {
 struct Item:Codable,Sendable { let id:Int; let text:String }
 struct Request:Decodable,Sendable { let restored:Bool; let selection:Bool; var tooLarge:Bool? = nil; let items:[Item] }
 private static let api = "window.__universalMacTranslationV3"
 private var browser = ""
 private var tab:BrowserScript.Tab?
 private var pageURL = ""
 private var token = ""
 var isBrowser:Bool { ["com.apple.Safari","com.google.Chrome"].contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") }

 private func evaluate(_ js:String,timeout:Int = 10) async throws -> String {
  guard let command = BrowserScript.javaScript(js,browser:browser,tab:tab) else { throw AppFailure.message("Open a page in Safari or Google Chrome") }
  return try await BrowserScript.run(BrowserScript.bounded(command,timeout:timeout)).first?.text ?? ""
 }
 private func described(_ error:any Error)->any Error {
  guard let failure = error as? BrowserScript.Failure else { return error }
  let message = failure.message
  if failure.timedOut { return AppFailure.message("The browser is not responding. Try again.") }
  if browser=="Safari",message.localizedCaseInsensitiveContains("JavaScript"),["Apple Events","AppleScript","allow","disabled","turned off","разреш","отключ"].contains(where:{message.localizedCaseInsensitiveContains($0)}) {
   return AppFailure.message("Safari: open Safari → Settings… → Developer and turn on ‘Allow JavaScript from Apple Events’. If Developer is hidden, enable web developer features in Settings… → Advanced.")
  }
  if message.contains("JavaScript through AppleScript is turned off") { return AppFailure.message("Chrome: enable View → Developer → Allow JavaScript from Apple Events in the window where you translate.") }
  return AppFailure.message(String(format:L("Translation error in %@: %@"),browser,message))
 }
 func checkAccess(browserName:String) async throws {
  browser = browserName
  do { _ = try await evaluate("JSON.stringify({ready:true})",timeout:3) } catch { throw described(error) }
 }
 private func json(_ text:String) throws -> String { String(data:try JSONEncoder().encode(text),encoding:.utf8)! }

 func begin(browserName:String) async throws -> Request {
  browser = browserName;tab = nil;pageURL = "";token = UUID().uuidString
  guard let url = Bundle.main.url(forResource:"browserTranslation",withExtension:"js") else { throw AppFailure.message("Browser translation module is missing") }
  let module = try String(contentsOf:url,encoding:.utf8)
  do {
   guard ["Safari","Google Chrome"].contains(browser) else { throw AppFailure.message("Open a page in Safari or Google Chrome") }
   // Stay with this tab even if the user switches to another one.
   let current = try await BrowserScript.run(BrowserScript.bounded(BrowserScript.currentTab(browser),timeout:10))
   if current.count == 2,let index = Int(current[1].text) { tab = BrowserScript.Tab(window:current[0].literal,index:index) }
   pageURL = try await evaluate("location.href")
   _ = try await evaluate(module)
   let raw = try await evaluate("\(Self.api).begin(\(try json(token)))")
   guard !raw.isEmpty,let data = raw.data(using:.utf8) else { throw AppFailure.message("The browser did not return page text") }
   let request = try JSONDecoder().decode(Request.self,from:data)
   if request.tooLarge == true { throw AppFailure.message("The page is too large. Select a part of it.") }
   return request
  } catch { throw described(error) }
 }

 /// Tabs are addressed by position, which changes when others are moved or closed.
 private func findTab() async -> Bool {
  guard let window = tab?.window,let owner = try? json(token),
        let count = try? await BrowserScript.run(BrowserScript.bounded(BrowserScript.tabCount(browser,window:window),timeout:3)).first.flatMap({ Int($0.text) }) else { return false }
  let previous = tab
  for index in 1..<max(1,count+1) {
   tab = BrowserScript.Tab(window:window,index:index)
   do { if try await evaluate("\(Self.api)?.owns(\(owner)) ?? 'no'",timeout:2) == "yes" { return true } }
   catch let failure as BrowserScript.Failure where failure.timedOut { break }
   catch { continue }
  }
  tab = previous
  return false
 }
 private func call(_ body:String,samePage:Bool,timeout:Int = 10) async throws -> String {
  let page = samePage ? "&&location.href===\(try json(pageURL))" : ""
  let script = "(()=>{const t=\(Self.api);return t&&t.owns(\(try json(token)))==='yes'\(page)?t.\(body):'gone'})()"
  do {
   let answer = try await evaluate(script,timeout:timeout)
   if !["","gone"].contains(answer) { return answer }
  } catch let failure as BrowserScript.Failure where failure.timedOut { throw described(failure) }
  catch { }
  guard await findTab() else { return "gone" }
  do { return try await evaluate(script,timeout:timeout) } catch { throw described(error) }
 }
 func apply(id:Int,text:String) async throws {
  let answer = try await call("apply(\(try json(token)),\(id),\(try json(text)))",samePage:true)
  guard ["ok","unchanged","skipped"].contains(answer) else { throw AppFailure.message("The page changed; translation stopped") }
 }
 func finish() async { _ = try? await call("finish(\(try json(token)))",samePage:false,timeout:5) }
 @discardableResult func rollback() async -> Bool { (try? await call("rollback(\(try json(token)))",samePage:false,timeout:5)) == "ok" }
}
