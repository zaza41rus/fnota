import AppKit
final class ShortcutView:NSTextView {
 override func performKeyEquivalent(with event:NSEvent)->Bool {
  if event.modifierFlags.contains(.command),event.keyCode == 9 {
   if CommandLine.arguments.contains("slow") {
    DispatchQueue.main.asyncAfter(deadline:.now()+1.1) { self.paste(nil) }
   } else { paste(nil) }
   return true
  }
  return super.performKeyEquivalent(with:event)
 }
}
@main struct Fixture {
 @MainActor static func main(){
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let menu = NSMenu()
  for title in ["Fixture","Edit"] {
   let item = menu.addItem(withTitle:title,action:nil,keyEquivalent:"")
   item.submenu = NSMenu(title:title)
   if title == "Edit" && CommandLine.arguments.contains("menu") {
    item.submenu?.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
   }
  }
  app.mainMenu = menu
  let w = NSWindow(contentRect:NSRect(x:100,y:100,width:430,height:100),styleMask:[.titled],backing:.buffered,defer:false)
  w.title = "fnota · Dictation test"
  let floating = NSPanel(contentRect:NSRect(x:130,y:145,width:350,height:80),styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
  floating.level = .floating
  floating.title = "fnota · Floating input"
  let underneath = ShortcutView(frame:w.contentView!.bounds)
  let field = ShortcutView(frame:w.contentView!.bounds)
  field.isRichText = false
  w.contentView = field
  if !CommandLine.arguments.contains("external") {
  w.makeKeyAndOrderFront(nil)
  w.makeFirstResponder(field)
  app.activate(ignoringOtherApps:true)
  }
  if CommandLine.arguments.contains("panel") {
   w.contentView = underneath
   w.makeFirstResponder(underneath)
   floating.contentView = field
   floating.makeKeyAndOrderFront(nil)
   floating.makeFirstResponder(field)
  }
  if CommandLine.arguments.contains("switch") {
   Timer.scheduledTimer(withTimeInterval:1.45,repeats:false) { _ in
    MainActor.assumeIsolated {
     floating.contentView = underneath
     floating.makeKeyAndOrderFront(nil)
     floating.makeFirstResponder(underneath)
    }
   }
   Timer.scheduledTimer(withTimeInterval:2.8,repeats:false) { _ in
    MainActor.assumeIsolated { exit(field.string == "Проверка" && underneath.string.isEmpty ? 0 : 6) }
   }
  }
  Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){ timer in
   MainActor.assumeIsolated { if CommandLine.arguments.contains("background") && !field.string.isEmpty { exit(5) }; if !underneath.string.isEmpty { exit(4) }; if field.string == "Проверка ввода текста" { timer.invalidate(); DispatchQueue.main.asyncAfter(deadline:.now()+0.5){exit(0)} } }
  }
  Timer.scheduledTimer(withTimeInterval:7,repeats:false){ _ in exit(2) }
  app.run()
 }
}
