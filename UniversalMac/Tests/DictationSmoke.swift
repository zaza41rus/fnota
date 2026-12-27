import AppKit
@main struct DictationSmoke {
 @MainActor static func main() async {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let verify = SelectionBridge.confirmsInsertion
  precondition(verify("🙂аб","🙂 наш аб",NSRange(location:2,length:0)," наш "))
  precondition(verify("раз два","раз три",NSRange(location:4,length:3),"три"))
  precondition(verify("да","да да",nil," да"))
  precondition(verify("да","да\u{a0}нет",NSRange(location:2,length:0)," нет"))
  precondition(!verify("да","да",nil," да"))
  precondition(!verify("да","да нет",NSRange(location:NSNotFound,length:1)," нет"))
  precondition(!verify("да","да другое",NSRange(location:2,length:0)," нет"))
  precondition(verify("один","один два\n",NSRange(location:4,length:0)," два"))
  precondition(verify("один","один два",NSRange(location:0,length:0)," два"))
  let screen = NSRect(x:-1440,y:40,width:1440,height:850)
  for rect in [nil,NSRect.zero,NSRect(x:10,y:10,width:100,height:45),NSRect(x:-900,y:50,width:450,height:340)] {
   precondition(screen.contains(Overlay.placement(window:rect,screen:screen)))
  }
  let wave = Overlay()
  let original = NSWorkspace.shared.frontmostApplication?.processIdentifier
  guard let display = NSScreen.main else { fatalError("missing display") }
  wave.showPreparingRecording { display.frame }
  guard let panel = app.windows.compactMap({$0 as? NSPanel}).first(where:{$0.isVisible}) else { fatalError("missing wave") }
  precondition(panel.ignoresMouseEvents && !panel.isKeyWindow && panel.level == .popUpMenu)
  wave.showRecording { display.frame }
  precondition(app.windows.filter { $0.isVisible && $0 is NSPanel }.count == 1)
  wave.updateRecordingLevel(0.7)
  try? await Task.sleep(for:.milliseconds(400))
  precondition(panel.frame.minY == display.frame.minY)
  precondition(panel.isVisible && original == NSWorkspace.shared.frontmostApplication?.processIdentifier)
  wave.finishRecording()
  try? await Task.sleep(for:.seconds(1))
  precondition(!panel.isVisible)
  wave.notify("Dictation copied")
  guard let notice = app.windows.compactMap({$0 as? NSPanel}).first(where:{$0.isVisible}) else { fatalError("missing message") }
  precondition(!notice.isKeyWindow && display.frame.contains(notice.frame) && notice.frame.width > 100)
  precondition(original == NSWorkspace.shared.frontmostApplication?.processIdentifier)
  wave.notify(String(repeating:"Long translated text. ",count:200),detail:true)
  precondition(!notice.isVisible && app.windows.filter { $0.isVisible && $0 is NSPanel }.count == 1)
  precondition(wave.hide() && !wave.hide())
  print("PASS insertion checks, screens, fullscreen panel, focus, timer and dismissal")
 }
}
