import AppKit
@main struct SkyTest {
 @MainActor static func main() {
 let app = NSApplication.shared
 app.setActivationPolicy(.accessory)
 Task { @MainActor in
 let bridge = SelectionBridge()
 try? await Task.sleep(for:.milliseconds(300))
func attr(_ el:AXUIElement,_ key:String)->CFTypeRef? { var v:CFTypeRef?;AXUIElementCopyAttributeValue(el,key as CFString,&v);return v }
guard let sky=NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.sky.dive").first else { exit(5) }
let root=AXUIElementCreateApplication(sky.processIdentifier)
func field(_ e:AXUIElement)->AXUIElement? {
 if attr(e,"AXRole") as? String == "AXTextArea" {return e}
 for c in attr(e,"AXChildren") as? [AXUIElement] ?? [] {if let f=field(c){return f}}
 return nil
}
if let f=field(root),attr(f,"AXValue") as? String == "",attr(f,"AXPlaceholderValue") as? String == "Control computer" {
 var pt=CGPoint.zero;AXValueGetValue(attr(f,"AXPosition") as! AXValue,.cgPoint,&pt);pt.x+=48;pt.y+=10
 var hit:AXUIElement?,owner:pid_t=0
 AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pt.x),Float(pt.y),&hit)
 guard let hit,AXUIElementGetPid(hit,&owner) == .success,owner==sky.processIdentifier else {exit(1)}
 let old=CGEvent(source:nil)?.location
 for t in [CGEventType.leftMouseDown,.leftMouseUp] {CGEvent(mouseEventSource:nil,mouseType:t,mouseCursorPosition:pt,mouseButton:.left)?.post(tap:.cghidEventTap)}
 try? await Task.sleep(for:.milliseconds(450))
 if let old {CGWarpMouseCursorPosition(old)}
 await bridge.prepareDictationTarget(live:true)
 guard let pid = Mirror(reflecting:bridge).children.first(where:{$0.label=="pid"})?.value as? pid_t,pid == sky.processIdentifier,
       Mirror(reflecting:bridge).children.first(where:{$0.label=="directPanel"}).map({Mirror(reflecting:$0.value).children.count == 1}) == true else {print("not targeted",bridge.failureReason);exit(2)}
 var test=""
 var passed=true
 for word in ["Проверка","ввода","текста"] {
  guard attr(f,"AXValue") as? String == test else {exit(3)}
  let status=await bridge.insertLiveDictation(word,continuation:!test.isEmpty)
  print(status,bridge.failureReason)
  guard case .inserted = status else {passed=false;break}
  test += (test.isEmpty ? "" : " ")+word
 }
 if !test.isEmpty,attr(f,"AXValue") as? String == test {
  var r=CFRange(location:0,length:test.utf16.count)
  if AXUIElementSetAttributeValue(f,"AXSelectedTextRange" as CFString,AXValueCreate(.cfRange,&r)!) == .success,attr(f,"AXSelectedText") as? String == test {
    print("remove",AXUIElementSetAttributeValue(f,"AXSelectedText" as CFString,"" as CFString).rawValue)
  }
  print("empty",attr(f,"AXValue") as? String == "")
 }
 guard passed,attr(f,"AXValue") as? String == "" else {exit(4)}
 exit(0)
 }
 print("missing or nonempty field")
 exit(5)
 }
 app.run()
 }
}
