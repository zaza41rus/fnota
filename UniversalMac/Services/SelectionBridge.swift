import AppKit
import ApplicationServices
import Carbon
import OSLog
@MainActor final class SelectionBridge {
 var closeStatusPopover: (() -> Bool)?
 private var previousApplication:NSRunningApplication?
 private var activationObserver:NSObjectProtocol?
 private let pasteLog = Logger(subsystem:"local.safarilocalru.UniversalMac.CodexStats",category:"DictationPaste")
 private struct PanelClick {
  let point:CGPoint
  let owner:pid_t
  let window:Int
  let front:pid_t?
 }
 private var mouseMonitor:Any?
 private var clickedPanel:PanelClick?
 private var directPanel:PanelClick?

 init() {
  mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
   MainActor.assumeIsolated {
    guard let self else { return }
    self.clickedPanel = nil
    guard event.type == .leftMouseDown,let point = event.cgEvent?.location else { return }
    self.clickedPanel = self.panelAt(point)
   }
  }
  if let app=NSWorkspace.shared.frontmostApplication,app.bundleIdentifier != Bundle.main.bundleIdentifier { previousApplication=app }
  activationObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] note in
   guard let app=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
   let id=app.processIdentifier
   Task { @MainActor in
    guard let self,let app=NSRunningApplication(processIdentifier:id),app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
    if self.clickedPanel?.front != id { self.clickedPanel = nil }
    self.previousApplication=app
   }
  }
 }
 // A floating editor can leave the underlying app and its AX field active.
 // Only an explicit click in a visible, elevated window can override that field.
 private func panelAt(_ point:CGPoint)->PanelClick? {
  let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
  guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
  for info in windows {
   guard let layer = info[kCGWindowLayer as String] as? Int,layer > 0,
         let owner = info[kCGWindowOwnerPID as String] as? Int,
         owner != Int(ProcessInfo.processInfo.processIdentifier),
         let number = info[kCGWindowNumber as String] as? Int,
         let bounds = info[kCGWindowBounds as String] as? [String:Any],
         let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary),rect.contains(point) else { continue }
   var hit:AXUIElement?,actual:pid_t = 0
   guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
         let hit,AXUIElementGetPid(hit,&actual) == .success else { return nil }
   if actual == pid_t(owner),actual != front {
    return PanelClick(point:point,owner:actual,window:number,front:front)
   }
  }
  return nil
 }

 private func clickedEditor(_ click:PanelClick)->AXUIElement? {
  guard let now = panelAt(click.point),now.window == click.window,now.owner == click.owner,now.front == click.front else { return nil }
  let root = AXUIElementCreateApplication(click.owner)
  var budget = 90
  func find(_ node:AXUIElement,_ depth:Int)->AXUIElement? {
   guard depth < 14,budget > 0 else { return nil }
   budget -= 1
   if isTextInput(node),let origin = position(node) {
    var sizeValue:CFTypeRef?,size = CGSize.zero
    if AXUIElementCopyAttributeValue(node,kAXSizeAttribute as CFString,&sizeValue) == .success,
       let sizeValue,CFGetTypeID(sizeValue) == AXValueGetTypeID(),
       AXValueGetValue(sizeValue as! AXValue,.cgSize,&size),
       CGRect(origin:origin,size:size).insetBy(dx:-6,dy:-7).contains(click.point) { return node }
   }
   var children:CFTypeRef?
   let attr = depth == 0 ? kAXWindowsAttribute : kAXChildrenAttribute
   guard AXUIElementCopyAttributeValue(node,attr as CFString,&children) == .success else { return nil }
   for child in (children as? [AXUIElement] ?? []).prefix(90) {
    if let match = find(child,depth+1) { return match }
   }
   return nil
  }
  return find(root,0)
 }

 private func validPanel(_ click:PanelClick)->Bool {
  guard !secureTarget,!invalidated,!IsSecureEventInputEnabled(),
        clickedPanel?.window == click.window,clickedPanel?.point == click.point,
        let target,let field = clickedEditor(click),CFEqual(field,target),
        elementString(field,kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
        canInsert,let capturedText,attributeText(kAXValueAttribute) == capturedText,
        let selectionValue else { return false }
  var range:CFTypeRef?
  return AXUIElementCopyAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,&range) == .success && range.map { CFEqual($0,selectionValue) } == true
 }

 static func dismissStatusPanels(_ windows:[NSWindow],keyWindow:NSWindow?)->Bool {
  let panelID=NSUserInterfaceItemIdentifier("UniversalMac.StatusPanel")
  let panels=windows.filter { $0.isVisible && $0.identifier==panelID }
  let hadFocus=keyWindow?.identifier==panelID || (keyWindow==nil && !panels.isEmpty)
  for panel in panels { panel.orderOut(nil) }
  return hadFocus
 }
 // Follow the owner of keyboard focus, including nonactivating panels.
 private func inputApplication()->NSRunningApplication? {
  let system = AXUIElementCreateSystemWide()
  var owner:pid_t = 0
  if let element = axElement(system,kAXFocusedUIElementAttribute) ?? axElement(system,kAXFocusedApplicationAttribute),
     AXUIElementGetPid(element,&owner) == .success,let app = NSRunningApplication(processIdentifier:owner) {
   return app
  }
  return NSWorkspace.shared.frontmostApplication
 }
 func prepareDictationTarget(live:Bool = false) async {
  let panelHadFocus=closeStatusPopover?() ?? Self.dismissStatusPanels(NSApp.windows,keyWindow:NSApp.keyWindow)
  // Restore the previous app only when leaving our transient status panel.
  // Fn in Settings keeps that window open and does not activate another app.
  if panelHadFocus,NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier,let previousApplication,!previousApplication.isTerminated {
   previousApplication.activate()
   for _ in 0..<12 {
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == previousApplication.processIdentifier { break }
    try? await Task.sleep(for:.milliseconds(20))
   }
  }
  if live,AXIsProcessTrusted(),let app = inputApplication() {
   let root = AXUIElementCreateApplication(app.processIdentifier)
   if axElement(root,kAXFocusedUIElementAttribute) == nil {
    for name in ["AXManualAccessibility","AXEnhancedUserInterface"] {
     var writable:DarwinBoolean = false
     if AXUIElementIsAttributeSettable(root,name as CFString,&writable) == .success,writable.boolValue {
      AXUIElementSetAttributeValue(root,name as CFString,kCFBooleanTrue)
     }
    }
   }
  }
  captureTarget(live:live,dictating:true)
 }
 private(set) var failureReason = ""
 private func focusedElement(_ appPID:pid_t)->AXUIElement? {
  let app = AXUIElementCreateApplication(appPID)
  let system = AXUIElementCreateSystemWide()
  for root in [system,app] {
   var value:CFTypeRef?
   if AXUIElementCopyAttributeValue(root,kAXFocusedUIElementAttribute as CFString,&value) == .success,let value,CFGetTypeID(value) == AXUIElementGetTypeID() {
    let focused = value as! AXUIElement
    var owner:pid_t = 0
    guard AXUIElementGetPid(focused,&owner) == .success,owner == appPID else { continue }
    if liveTarget,elementString(focused,kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
       !isTextInput(focused),let editable = axElement(focused,"AXEditableAncestor") { return editable }
    if liveTarget,elementString(focused,kAXRoleAttribute) == "AXWebArea",
       elementString(focused,kAXSubroleAttribute) != kAXSecureTextFieldSubrole { continue }
    return focused
   }
  }
  return nil
 }
 private func failed(_ reason:String)->Bool {
  failureReason=reason
  pasteLog.notice("Paste blocked: \(reason, privacy: .public)")
  return false
 }
 private var capturedWindowNumber:Int?
 private var secureTarget = false
 private var liveTarget = false
 private func visibleWindows(_ appPID:pid_t)->[[String:Any]] {
  guard let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return [] }
  return list.filter { info in
   guard (info[kCGWindowOwnerPID as String] as? Int) == Int(appPID),
         let layer = info[kCGWindowLayer as String] as? Int,
         let bounds = info[kCGWindowBounds as String] as? [String:Any],
         let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
   return layer >= 0 && frame.width > 1 && frame.height > 1
  }
 }
 private func windowNumber(_ appPID:pid_t)->Int? { visibleWindows(appPID).first?[kCGWindowNumber as String] as? Int }
 private(set) var sentWithoutReadback = false
 private var capturedAt:TimeInterval = 0
 private func uninterrupted(_ appPID:pid_t)->Bool {
  guard inputApplication()?.processIdentifier == appPID else { return false }
  if let capturedWindow {
   guard let current = axElement(AXUIElementCreateApplication(appPID),kAXFocusedWindowAttribute),
         CFEqual(current,capturedWindow) else { return false }
  } else {
   guard let number = capturedWindowNumber,number == windowNumber(appPID) else { return false }
  }
  let elapsed = ProcessInfo.processInfo.systemUptime - capturedAt
  return [CGEventType.leftMouseDown,.rightMouseDown,.keyDown].allSatisfy {
   CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:$0) >= elapsed
  }
 }
 private var capturedWindow:AXUIElement?
 private var capturedIdentifier:String?
 private var capturedPosition:CGPoint?
 private var capturedRole:String?
 private var target: AXUIElement?
 private var pid: pid_t?
 private var selectionValue:CFTypeRef?
 private var capturedText:String?
 /// What this dictation has inserted and where, while every insertion could be read back.
 private var dictated:(start:Int,text:String)?
 private var dictationTracked = true
 private func track(_ range:NSRange?,_ text:String) {
  guard dictationTracked else { return }
  if let range,dictated == nil { dictated = (range.location,text) }
  else if let range,let previous = dictated,range == NSRange(location:previous.start+previous.text.utf16.count,length:0) {
   dictated = (previous.start,previous.text+text)
  } else { dictationTracked = false }
 }
 func captureTarget(live:Bool = false,dictating:Bool = false) {
  directPanel = nil
  sentWithoutReadback = false
  dictated = nil
  dictationTracked = true
  initialFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
  invalidated = false
  capturedAt = ProcessInfo.processInfo.systemUptime
  liveTarget = live
  target = nil; pid = nil; selectionValue = nil; capturedText = nil
  failureReason = "";capturedWindow=nil;capturedWindowNumber=nil;secureTarget=false;capturedIdentifier=nil;capturedPosition=nil;capturedRole=nil
  guard AXIsProcessTrusted() else { _ = failed("Accessibility permission missing");return }
  if dictating,let click = clickedPanel,click.front == initialFront,
     let now = panelAt(click.point),now.window == click.window,now.owner == click.owner {
   directPanel = click
   guard let field = clickedEditor(click) else { _ = failed("Floating input cannot be verified");return }
   rememberField(field,owner:click.owner)
   return
  }
  guard let app = inputApplication(),app.bundleIdentifier != Bundle.main.bundleIdentifier else { _ = failed("Focus is still in fnota");return }
  pid=app.processIdentifier;capturedWindowNumber=windowNumber(app.processIdentifier)
  var window:CFTypeRef?
  AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier),kAXFocusedWindowAttribute as CFString,&window)
  if let window,CFGetTypeID(window)==AXUIElementGetTypeID() { capturedWindow=(window as! AXUIElement) }
  guard let focused = focusedElement(app.processIdentifier) else { failureReason="Application does not expose its field; using system paste";return }
  rememberField(focused,owner:app.processIdentifier)
 }
 private func rememberField(_ focused:AXUIElement,owner:pid_t) {
  var subrole:CFTypeRef?; AXUIElementCopyAttributeValue(focused,kAXSubroleAttribute as CFString,&subrole)
  guard subrole as? String != kAXSecureTextFieldSubrole else { secureTarget=true;_ = failed("Secure field");return }
  target = focused; pid = owner
  capturedIdentifier = elementString(focused,"AXIdentifier") ?? elementString(focused,"AXDOMIdentifier")
  capturedRole = elementString(focused,kAXRoleAttribute)
  capturedPosition = position(focused)
  AXUIElementCopyAttributeValue(focused,kAXSelectedTextRangeAttribute as CFString,&selectionValue)
  capturedText = attributeText(kAXValueAttribute)
 }
 private func elementString(_ element:AXUIElement,_ name:String)->String? {
  var value:CFTypeRef?;guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success else { return nil }
  return value as? String
 }
 private func position(_ element:AXUIElement)->CGPoint? {
  var value:CFTypeRef?;guard AXUIElementCopyAttributeValue(element,kAXPositionAttribute as CFString,&value) == .success,let value,CFGetTypeID(value)==AXValueGetTypeID() else { return nil }
  var point=CGPoint.zero;return AXValueGetValue(value as! AXValue,.cgPoint,&point) ? point:nil
 }
 private func sameLogicalField(_ focused:AXUIElement,_ original:AXUIElement,_ pid:pid_t)->Bool {
  if CFEqual(focused,original) { return true }
  guard let capturedWindow else { return false }
  var window:CFTypeRef?
  guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid),kAXFocusedWindowAttribute as CFString,&window) == .success,let window,CFEqual(window,capturedWindow) else { return false }
  if let id=capturedIdentifier,!id.isEmpty {
   return id == (elementString(focused,"AXIdentifier") ?? elementString(focused,"AXDOMIdentifier"))
  }
  guard let role=capturedRole,[kAXTextFieldRole,kAXTextAreaRole,kAXComboBoxRole].contains(role),elementString(focused,kAXRoleAttribute)==role,let before=capturedPosition,let after=position(focused) else { return false }
  return abs(before.x-after.x)<1 && abs(before.y-after.y)<1 && elementString(focused,kAXValueAttribute)==capturedText
 }
 private func attributeText(_ name:String)->String? { guard let target else { return nil };var value:CFTypeRef?;guard AXUIElementCopyAttributeValue(target,name as CFString,&value) == .success else { return nil };return value as? String }
 func selectedText()->String? { attributeText(kAXSelectedTextAttribute) }
 var canInsert:Bool {
  guard let target else { return false };var settable:DarwinBoolean = false
  return AXUIElementIsAttributeSettable(target,kAXSelectedTextAttribute as CFString,&settable) == .success && settable.boolValue
 }
 private func unchangedTarget(requireContent:Bool = true)->Bool {
  guard let target,let pid else { return failed(failureReason.isEmpty ? "No saved input field" : failureReason) }
  guard inputApplication()?.processIdentifier == pid else { return failed("The active application changed") }
  guard let focused=focusedElement(pid),sameLogicalField(focused,target,pid) else { return failed("Focus moved to another field") }
  guard elementString(focused,kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return failed("Secure field") }
  self.target = focused
  if !requireContent { return true }
  if let capturedText,attributeText(kAXValueAttribute) != capturedText { return failed("Text changed") }
  if let selectionValue {
   var current:CFTypeRef?;AXUIElementCopyAttributeValue(focused,kAXSelectedTextRangeAttribute as CFString,&current)
   guard let current,CFEqual(current,selectionValue) else { return failed("Selection changed") }
  }
  return true
 }
 func dictationText(_ text:String)->String {
  guard let capturedText=attributeText(kAXValueAttribute),!capturedText.isEmpty else { return text }
  var liveRange:CFTypeRef?
  if let target { AXUIElementCopyAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,&liveRange) }
  var previous = capturedText
  if let selectionValue=liveRange,CFGetTypeID(selectionValue) == AXValueGetTypeID() {
   var range=CFRange()
   if AXValueGetValue(selectionValue as! AXValue,.cfRange,&range) {
    let end = min(range.location,(capturedText as NSString).length)
    previous = (capturedText as NSString).substring(to:max(0,end))
   }
  }
  return previous.last?.isWhitespace == false && text.first?.isWhitespace == false ? " " + text : text
 }
 private func pasteMenuItem(_ appPID:pid_t)->AXUIElement? {
  var bar:CFTypeRef?
  guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(appPID),kAXMenuBarAttribute as CFString,&bar) == .success,let bar,CFGetTypeID(bar)==AXUIElementGetTypeID() else { return nil }
  func search(_ element:AXUIElement,_ depth:Int)->AXUIElement? {
   guard depth<5 else { return nil }
   if elementString(element,kAXMenuItemCmdCharAttribute)?.lowercased()=="v" {
    var modifiers:CFTypeRef?,enabled:CFTypeRef?
    AXUIElementCopyAttributeValue(element,kAXMenuItemCmdModifiersAttribute as CFString,&modifiers)
    AXUIElementCopyAttributeValue(element,kAXEnabledAttribute as CFString,&enabled)
    if (modifiers as? NSNumber)?.intValue==0,(enabled as? NSNumber)?.boolValue==true { return element }
   }
   var children:CFTypeRef?
   if AXUIElementCopyAttributeValue(element,kAXChildrenAttribute as CFString,&children) == .success,let items=children as? [AXUIElement] {
    for child in items { if let result=search(child,depth+1) { return result } }
   }
   return nil
  }
  return search(bar as! AXUIElement,0)
 }
 private var initialFront:pid_t?
 private var invalidated = false
 private func focusStillStable(_ owner:pid_t)->Bool {
  guard !invalidated else { return false }
  let elapsed = ProcessInfo.processInfo.systemUptime - capturedAt
  guard initialFront == NSWorkspace.shared.frontmostApplication?.processIdentifier,
        !IsSecureEventInputEnabled(),!secureTarget,
        [CGEventType.leftMouseDown,.rightMouseDown,.otherMouseDown].allSatisfy({
          CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:$0) >= elapsed
        }) else {
   invalidated = true
   return failed("Input focus changed during dictation")
  }
  return inputApplication()?.processIdentifier == owner
 }

 private func validDestination(_ owner:pid_t)->Bool {
  if let directPanel { return owner == directPanel.owner && validPanel(directPanel) }
  guard focusStillStable(owner) else { return false }
  if let capturedWindow {
   guard let current = axElement(AXUIElementCreateApplication(owner),kAXFocusedWindowAttribute),
         CFEqual(current,capturedWindow) else { return false }
  }
  if target == nil {
   guard uninterrupted(owner) else { return false }
   if let field = focusedElement(owner) { rememberField(field,owner:owner) }
   else { return true }
  }
  return !secureTarget && unchangedTarget()
 }
 private func postPasteShortcut(_ appPID:pid_t)->Bool {
  guard focusStillStable(appPID),CGPreflightPostEventAccess(),
        let source = CGEventSource(stateID:.privateState),
        let down = CGEvent(keyboardEventSource:source,virtualKey:9,keyDown:true),
        let up = CGEvent(keyboardEventSource:source,virtualKey:9,keyDown:false)
  else { return failed("Cannot send the paste shortcut") }
  let character:[UniChar] = [0x0076]
  for event in [down,up] {
   event.flags = .maskCommand
   character.withUnsafeBufferPointer {
    event.keyboardSetUnicodeString(stringLength:$0.count,unicodeString:$0.baseAddress)
   }
   // Keyboard focus can belong to a nonactivating panel above the
   // frontmost application. Let WindowServer route both halves of ⌘V.
   event.post(tap:.cgSessionEventTap)
  }
  return true
 }
 func insert(_ text:String,selectInserted:Bool = false)->Bool {
  guard !text.isEmpty else { return false }
  guard unchangedTarget(),let target else { return false }
  if canInsert,AXUIElementSetAttributeValue(target,kAXSelectedTextAttribute as CFString,text as CFString) == .success {
   if let selectionValue,CFGetTypeID(selectionValue) == AXValueGetTypeID() {
    var range = CFRange();let value = selectionValue as! AXValue
    if AXValueGetValue(value,.cfRange,&range) { if selectInserted { range.length = text.utf16.count } else { range.location += text.utf16.count; range.length = 0 }; if let updated = AXValueCreate(.cfRange,&range) { AXUIElementSetAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,updated) } }
   }
   return true
  }
  return false
 }

 private func axElement(_ element:AXUIElement,_ attribute:String)->AXUIElement? {
  var value:CFTypeRef?
  guard AXUIElementCopyAttributeValue(element,attribute as CFString,&value) == .success,
        let value,CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
  return (value as! AXUIElement)
 }

 private func isTextInput(_ element:AXUIElement)->Bool {
  let role = elementString(element,kAXRoleAttribute) ?? ""
  return [kAXTextFieldRole,kAXTextAreaRole,kAXComboBoxRole].contains(role)
 }
 enum LiveInsertion {
  case inserted, deferred, unconfirmed
 }

 func insertLiveDictation(_ words:String,continuation:Bool) async -> LiveInsertion {
  guard let pid,validDestination(pid) else { return .deferred }
  let text = continuation ? " " + words : dictationText(words)
  if directPanel != nil { return await pasteFinal(text) }
  return await pasteLive(text)
 }

 private static func normalized(_ text:String)->String {
  text.split(whereSeparator: { $0.isWhitespace || $0 == "\u{200B}" }).joined(separator:" ")
 }
 static func confirmsInsertion(before:String,after:String,range:NSRange?,text:String)->Bool {
  guard after != before,!text.isEmpty else { return false }
  let source = before as NSString
  if let range {
   guard range.location >= 0,range.location <= source.length,range.length >= 0,
         range.length <= source.length-range.location else { return false }
   let expected = source.replacingCharacters(in:range,with:text)
   if after == expected { return true }
   // Rich text editors commonly expose spaces as nonbreaking spaces.
   if normalized(after) == normalized(expected) { return true }
   // Some AX ranges are document-relative; accept only a single insertion
   // that reproduces the result with the rest of the document unchanged.
   if range.length == 0 && normalized(after) == normalized(before + text) { return true }
   return false
  }
  return after == before + text || (!before.contains(text) && after.contains(text))
 }

 private func pasteLive(_ text:String) async -> LiveInsertion {
  let clipboard = NSPasteboard.general
  let saved = (clipboard.pasteboardItems ?? []).map { item in
   item.types.compactMap { type in item.data(forType:type).map { (type,$0) } }
  }
  clipboard.clearContents()
  clipboard.setString(text,forType:.string)
  let change = clipboard.changeCount
  defer {
   if clipboard.changeCount == change {
    clipboard.clearContents()
    let items = saved.map { contents in
     let item = NSPasteboardItem()
     for (type,data) in contents { item.setData(data,forType:type) }
     return item
    }.filter { !$0.types.isEmpty }
    if !items.isEmpty { clipboard.writeObjects(items) }
   }
  }
  return await pasteFinal(text)
 }

 // One delivery path for both streaming chunks and the last utterance.
 func pasteFinal(_ text:String) async -> LiveInsertion {
  guard !text.isEmpty,let pid,validDestination(pid) else { return .deferred }
  if let click = directPanel {
   guard let target,let before = capturedText,let range = textRange(selectionValue),
         AXUIElementSetAttributeValue(target,kAXSelectedTextAttribute as CFString,text as CFString) == .success else { return .deferred }
   for _ in 0..<20 {
    if let after = attributeText(kAXValueAttribute),Self.confirmsInsertion(before:before,after:after,range:range,text:text) {
     refreshLiveSelection(target)
     pasteLog.notice("Floating editor confirmed insertion")
     return .inserted
    }
    guard clickedPanel?.window == click.window else { break }
    try? await Task.sleep(for:.milliseconds(25))
   }
   return .unconfirmed
  }
  guard NSPasteboard.general.string(forType:.string) == text else { return .deferred }
  // A floating keyboard owner may differ from the owner of the menu bar.
  // Never activate the underlying app's menu in that case.
  let menu = initialFront == pid && capturedWindow != nil ? pasteMenuItem(pid) : nil
  guard validDestination(pid),NSPasteboard.general.string(forType:.string) == text else { return .deferred }
  let readable = target.map(isTextInput) == true
  if !readable {
   guard uninterrupted(pid),menu != nil || target == nil || canInsert || capturedRole == "AXGroup" else { return .deferred }
  }
  let before = capturedText
  let range = textRange(selectionValue)
  let accepted = menu.map { AXUIElementPerformAction($0,kAXPressAction as CFString) == .success } ?? false
  if !accepted {
   guard validDestination(pid),NSPasteboard.general.string(forType:.string) == text,
         postPasteShortcut(pid) else { return .deferred }
  }
  pasteLog.notice("Paste menu=\(accepted,privacy:.public), readable=\(readable,privacy:.public)")
  if readable,let before {
   let result = await confirmEdit(before:before,range:range,text:text)
   if result == .inserted { track(range,text) } else { dictationTracked = false }
   return result
  }
  sentWithoutReadback = true
  try? await Task.sleep(for:.milliseconds(240))
  return .inserted
 }

 /// Replaces this dictation's own words with a more accurate version, in one undoable paste.
 /// Any change in the field, cursor or focus since the last insertion leaves the text alone.
 func correctDictation(_ better:String) async -> LiveInsertion {
  guard directPanel == nil,!sentWithoutReadback,dictationTracked,let dictated,
        let pid,validDestination(pid),let target,let value = capturedText,let caret = selectionValue,
        let edit = DictationCorrection.edit(value:value,caret:textRange(caret),start:dictated.start,inserted:dictated.text,better:better)
  else { return .deferred }
  var range = CFRange(location:edit.range.location,length:edit.range.length)
  guard let selection = AXValueCreate(.cfRange,&range),
        AXUIElementSetAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,selection) == .success else { return .deferred }
  let old = Self.normalized((value as NSString).substring(with:edit.range))
  var selected = false
  for _ in 0..<12 where !selected {
   var current:CFTypeRef?
   AXUIElementCopyAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,&current)
   selected = textRange(current) == edit.range && attributeText(kAXSelectedTextAttribute).map(Self.normalized) == old
   if !selected { try? await Task.sleep(for:.milliseconds(25)) }
  }
  if selected,attributeText(kAXValueAttribute) == value {
   refreshLiveSelection(target)
   let result = await pasteLive(edit.text)
   if result != .deferred { return result }
  }
  // Nothing was pasted: put the cursor back after the dictation.
  if attributeText(kAXValueAttribute) == value { AXUIElementSetAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,caret) }
  return .deferred
 }

 private func confirmEdit(before:String,range:NSRange?,text:String) async -> LiveInsertion {
  for _ in 0..<80 {
   try? await Task.sleep(for:.milliseconds(25))
   guard let pid,focusStillStable(pid) else { return .unconfirmed }
   // Web editors can briefly rebuild their focused node during paste.
   guard let focused = focusedElement(pid) else { continue }
   guard let original = target,sameLogicalField(focused,original,pid),
         elementString(focused,kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return .unconfirmed }
   self.target = focused
   if let after = attributeText(kAXValueAttribute),
      Self.confirmsInsertion(before:before,after:after,range:range,text:text) {
    // Wait for the selection update that some editors publish after the value.
    try? await Task.sleep(for:.milliseconds(35))
    guard focusStillStable(pid),unchangedTarget(requireContent:false),
          attributeText(kAXValueAttribute) == after,let current = self.target else { continue }
    refreshLiveSelection(current)
    return .inserted
   }
  }
  // A delayed paste may still arrive. Never dispatch it twice.
  pasteLog.notice("Live paste could not be verified")
  return .unconfirmed
 }

 private func refreshLiveSelection(_ element:AXUIElement) {
  capturedText = attributeText(kAXValueAttribute)
  var range:CFTypeRef?
  AXUIElementCopyAttributeValue(element,kAXSelectedTextRangeAttribute as CFString,&range)
  selectionValue = range
 }

 private func textRange(_ value:CFTypeRef?)->NSRange? {
  guard let value,CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
  var range = CFRange()
  guard AXValueGetValue(value as! AXValue,.cfRange,&range),range.location >= 0,range.length >= 0 else { return nil }
  return NSRange(location:range.location,length:range.length)
 }

 func dictationWindowFrame()->NSRect? {
  guard let pid,inputApplication()?.processIdentifier == pid,
        let desktopTop = NSScreen.screens.first?.frame.maxY else { return nil }
  let screenRect:CGRect
  if let original = capturedWindow {
   guard let current = axElement(AXUIElementCreateApplication(pid),kAXFocusedWindowAttribute),
         CFEqual(current,original),let origin = position(current) else { return nil }
   var value:CFTypeRef?
   guard AXUIElementCopyAttributeValue(current,kAXSizeAttribute as CFString,&value) == .success,
         let value,CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
   var size = CGSize.zero
   guard AXValueGetValue(value as! AXValue,.cgSize,&size) else { return nil }
   screenRect = CGRect(origin:origin,size:size)
  } else {
   let windows = visibleWindows(pid)
   guard windows.count == 1,let capturedWindowNumber,let info = windows.first,
         (info[kCGWindowNumber as String] as? Int) == capturedWindowNumber,
         let bounds = info[kCGWindowBounds as String] as? [String:Any],
         let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return nil }
   screenRect = rect
  }
  return NSRect(x:screenRect.minX,y:desktopTop-screenRect.maxY,
                width:screenRect.width,height:screenRect.height)
 }

 func requestAccess() { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary) }
}
