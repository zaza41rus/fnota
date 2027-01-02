import AppKit
import Observation
import OSLog
import SwiftUI

@main enum UniversalMacApp {
 @MainActor static func main() {
  AppState.importStandardFeatureSettings()
  let app = NSApplication.shared
  let delegate = AppDelegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
 }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
 private let state = AppState()
 private let codexLimits = CodexLimitsMonitor()
 private let claudeLimits = ClaudeLimitsMonitor()
 private let statusItem = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
 private let popover = NSPopover()
 private var menuAnchor: NSPanel?
 private var settingsWindow: NSWindow?
 private var previousStatus: (items:[StatusLimitsImage.Item], awake:Bool)?

 func applicationDidFinishLaunching(_ notification: Notification) {
  NSApp.setActivationPolicy(.accessory)
  configureMenu()
  configureAppCommands()
  state.startServices()
  codexLimits.start()
  claudeLimits.start()
  observeStatus()
  if CommandLine.arguments.contains("--register-login-item") { state.login(true) }
  if CommandLine.arguments.contains("--configure-feature-permissions") {
   state.permissions.runSetup(voice:state.voiceEnabled,translation:state.translationEnabled)
  }
  if CommandLine.arguments.contains("--setup-closed-lid") {
   NSApp.activate()
   state.sleep.closedLid.setEnabled(true,awake:state.sleep.enabled)
  }
  if CommandLine.arguments.contains("--show-menu") {
   DispatchQueue.main.asyncAfter(deadline:.now() + 0.75) { [weak self] in
    self?.togglePopover()
   }
  }
  if let index = CommandLine.arguments.firstIndex(of:"--show-settings") {
   let arguments = CommandLine.arguments
   showSettings(index + 1 < arguments.count ? arguments[index + 1] : state.settingsPage)
  }
 }

 private func configureMenu() {
  let host = NSHostingController(rootView:
   AppMenu(state:state,codexLimits:codexLimits,claudeLimits:claudeLimits,openSettings:{ [weak self] in self?.showSettings($0) },
           closePopover:{ [weak self] in self?.popover.performClose(nil) })
   )
  host.sizingOptions = [.preferredContentSize]
  popover.contentViewController = host
  popover.behavior = .transient
  popover.animates = true
  popover.delegate = self
  statusItem.button?.target = self
  statusItem.button?.action = #selector(togglePopover)
  state.bridge.closeStatusPopover = { [weak self] in
   guard let self, self.popover.isShown else { return false }
   self.popover.close()
   return true
  }
 }

 @objc private func togglePopover() {
  if popover.isShown {
   popover.performClose(nil)
  } else if let button = statusItem.button {
   NSApp.activate()
   codexLimits.menuWillOpen()
   claudeLimits.menuWillOpen()
   if let host = popover.contentViewController {
    popover.contentSize = host.view.fittingSize
   }
   positionMenu(at:button,awake:state.sleep.active)
   popover.contentViewController?.view.window?.makeKey()
  }
 }

 // AppKit adds a gray surround to a status item hosting a popover, even
 // with highlight(false). Use a transparent positioning window while awake.
 private func positionMenu(at button:NSStatusBarButton,awake:Bool) {
  if awake, let window = button.window {
   let rect = window.convertToScreen(button.convert(button.bounds,to:nil))
   let panel = menuAnchor ?? NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],
                                     backing:.buffered,defer:false)
   panel.isOpaque = false
   panel.backgroundColor = .clear
   panel.hasShadow = false
   panel.ignoresMouseEvents = true
   panel.collectionBehavior = [.fullScreenAuxiliary,.ignoresCycle,.transient]
   panel.level = .statusBar
   panel.setFrame(rect,display:false)
   if let anchor = panel.contentView {
    menuAnchor = panel
    panel.orderFrontRegardless()
    button.highlight(false)
    popover.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:.minY)
    return
   }
  }
  popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
  button.highlight(true)
  menuAnchor?.orderOut(nil)
  menuAnchor = nil
 }

 func popoverDidShow(_ notification: Notification) {
  guard CommandLine.arguments.contains("--show-menu"),
        let button = statusItem.button, let anchorWindow = button.window,
        let menuWindow = popover.contentViewController?.view.window else { return }
  let anchor = anchorWindow.convertToScreen(button.convert(button.bounds,to:nil))
  let frame = menuWindow.frame
  Logger(subsystem:"local.safarilocalru.UniversalMac.CodexStats",category:"MenuGeometry")
   .notice("Opened popover: width \(frame.width, privacy: .public), height \(frame.height, privacy: .public), center offset \(frame.midX-anchor.midX, privacy: .public), below anchor \(frame.midY<anchor.minY, privacy: .public)")
 }

 func popoverDidClose(_ notification: Notification) {
  menuAnchor?.orderOut(nil)
  menuAnchor = nil
  statusItem.button?.highlight(false)
  if NSApp.isActive, settingsWindow?.isVisible != true { NSApp.deactivate() }
 }

 private func configureAppCommands() {
  let menu = NSMenu()
  let appItem = NSMenuItem()
  let appMenu = NSMenu()
  let settings = appMenu.addItem(withTitle:L("Settings…"),action:#selector(showCurrentSettings),keyEquivalent:",")
  settings.target = self
  appMenu.addItem(.separator())
  appMenu.addItem(withTitle:L("Quit"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
  appItem.submenu = appMenu
  menu.addItem(appItem)

  let editItem = NSMenuItem()
  let editMenu = NSMenu(title:"Edit")
  for (title, action, key) in [
   ("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),
   ("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")
  ] {
   editMenu.addItem(withTitle:L(title),action:NSSelectorFromString(action),keyEquivalent:key)
  }
  editItem.submenu = editMenu
  menu.addItem(editItem)
  NSApp.mainMenu = menu
 }

 @objc private func showCurrentSettings() {
  showSettings(state.settingsPage)
 }

 private func showSettings(_ page: String) {
  popover.close()
  state.settingsPage = page
  let window: NSWindow
  if let settingsWindow {
   window = settingsWindow
  } else {
   window = NSWindow(contentViewController:NSHostingController(rootView:ContentView(state:state)))
   window.styleMask.insert([.titled,.closable,.resizable,.miniaturizable])
   window.toolbarStyle = .unified
   window.setContentSize(NSSize(width:900,height:650))
   window.isReleasedWhenClosed = false
   window.center()
   settingsWindow = window
  }
  NSApp.activate()
  window.makeKeyAndOrderFront(nil)
 }

 private func observeStatus() {
  withObservationTracking {
   updateStatusButton()
  } onChange: { [weak self] in
   Task { @MainActor in self?.observeStatus() }
  }
 }

 private func updateStatusButton() {
  // Same order as in the menu; the tooltip names each number.
  let limits = [
   codexLimits.isRunning ? statusValue(.codex,"Codex",codexLimits.snapshot,now:codexLimits.now) : nil,
   statusValue(.claude,"Claude",claudeLimits.snapshot,now:claudeLimits.now)
  ].compactMap { $0 }
  let awake = state.sleep.active
  let items = limits.map(\.item)
  let appName = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "fnota"
  let title = ([appName,awake ? L("Keep macOS awake") : nil]
   .compactMap { $0 } + limits.map(\.description)).joined(separator:" · ")
  _ = state.uiLanguage
  guard let button = statusItem.button else { return }
  if previousStatus?.items != items || previousStatus?.awake != awake {
   Self.styleStatusButton(button, items:items, awake:awake)
   previousStatus = (items,awake)
   if popover.isShown {
    positionMenu(at:button,awake:awake)
   }
  }
  button.setAccessibilityLabel(title)
  button.toolTip = limits.isEmpty ? nil : limits.map(\.description).joined(separator:"\n")
 }

 private func statusValue(_ kind:StatusLimitsImage.Service,_ service:String,_ snapshot:UsageSnapshot?,now:Date) -> (item:StatusLimitsImage.Item, description:String)? {
  guard let window = snapshot?.statusItemWindow else { return nil }
  let title = L(window.windowDurationMins == 300 ? "5 hours" : "Week")
  if let reset = window.resetDate, reset <= now { return nil }
  if window.usedPercent >= 100, let reset = window.resetDate {
   let minutes = Int(ceil(reset.timeIntervalSince(now) / 60))
   let label = String(format:"%d:%02d",minutes / 60,minutes % 60)
   let duration = Duration.seconds(Double(minutes) * 60).formatted(
    .units(allowed:[.hours,.minutes],width:.wide).locale(Locale(identifier:state.uiLanguage)))
   return (.init(service:kind,label:label),"\(service) · \(title) · \(String(format:L("resets in %@"),duration))")
  }
  return (.init(service:kind,label:"\(window.remainingPercent)"),"\(service) · \(title) · \(String(format:L("%lld%% left"),Int64(window.remainingPercent)))")
 }

 private static func styleStatusButton(_ button:NSStatusBarButton, items:[StatusLimitsImage.Item], awake:Bool) {
  if items.isEmpty {
   let renderer = ImageRenderer(content:
    Text(verbatim:"fn")
     .font(.system(size:14,weight:.medium,design:.rounded))
     .foregroundStyle(.white)
     .fixedSize()
   )
   renderer.scale = button.window?.backingScaleFactor ?? 2
   let image = renderer.nsImage
   image?.isTemplate = !awake
   button.image = image
  } else { button.image = StatusLimitsImage.make(items,awake:awake) }
  // Tint the button's own backing layer, keeping AppKit's hit area and spacing.
  button.wantsLayer = true
  button.layer?.cornerRadius = awake ? button.bounds.height / 2 : 0
  button.layer?.backgroundColor = awake ? NSColor.systemBlue.cgColor : nil
 }

 func applicationWillTerminate(_ notification: Notification) {
  state.overlay.hideRecording()
  state.captions.stop()
  state.audio.restoreOutput()
  state.sleep.stop(preservePreference:true)
  state.shortcuts.unregister()
  state.keyboardLayoutSwitcher.stop()
 }
}
