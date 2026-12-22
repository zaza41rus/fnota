import AppKit
@main struct ChromePasteSmoke {
 @MainActor static func main() async throws {
  _ = NSApplication.shared
  func attr(_ e:AXUIElement,_ key:String)->CFTypeRef? {
   var v:CFTypeRef?
   AXUIElementCopyAttributeValue(e,key as CFString,&v)
   return v
  }
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier:"com.google.Chrome")
  let id = "fnota QA 81053"
  func ownsTestWindow(_ a:NSRunningApplication)->Bool {
   let root = AXUIElementCreateApplication(a.processIdentifier)
   guard let w = attr(root,kAXFocusedWindowAttribute) else {return false}
   return (attr(w as! AXUIElement,kAXTitleAttribute) as? String)?.hasPrefix(id) == true
  }
  guard let app = apps.first(where:ownsTestWindow) else {print("No fixture window");exit(2)}
  app.activate()
  try await Task.sleep(for:.milliseconds(450))
  let bridge = SelectionBridge()
  await bridge.prepareDictationTarget(live:true)
  let root = AXUIElementCreateApplication(app.processIdentifier)
  func find(_ el:AXUIElement,_ depth:Int) -> AXUIElement? {
   if depth > 32 { return nil }
   if attr(el,"AXTitle") as? String == id || attr(el,"AXDescription") as? String == id {
    if ["AXTextArea","AXTextField"].contains(attr(el,"AXRole") as? String ?? "") {return el}
   }
   for child in attr(el,"AXChildren") as? [AXUIElement] ?? [] {
    if let result = find(child,depth+1) { return result }
   }
   return nil
  }
  if let field = find(attr(root,"AXFocusedWindow") as! AXUIElement,0) {
   print("focus",AXUIElementSetAttributeValue(field,"AXFocused" as CFString,kCFBooleanTrue).rawValue)
   try await Task.sleep(for:.milliseconds(300))
   await bridge.prepareDictationTarget(live:true)
  }
  var expected = ""
  for word in ["Проверка","ввода","текста"] {
   guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
         ownsTestWindow(app),let value = attr(root,kAXFocusedUIElementAttribute),
         let captured = Mirror(reflecting:bridge).children.first(where:{$0.label=="pid"})?.value as? pid_t,
         captured == app.processIdentifier else {print("Focus unavailable");exit(3)}
   let field = value as! AXUIElement
   guard ["AXTextArea","AXTextField"].contains(attr(field,kAXRoleAttribute) as? String ?? ""), attr(field,kAXTitleAttribute) as? String == id || attr(field,kAXDescriptionAttribute) as? String == id,
         attr(field,kAXValueAttribute) as? String == expected else {print("Unexpected test field",attr(field,kAXRoleAttribute) as Any);exit(4)}
   let result = await bridge.insertLiveDictation(word,continuation:!expected.isEmpty)
   expected += (expected.isEmpty ? "" : " ") + word
   let matches = attr(field,kAXValueAttribute) as? String == expected
   print(result,matches,bridge.failureReason)
   guard matches,case .inserted = result else { exit(5) }
  }
 }
}
