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
 private let statusItem = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
 private let popover = NSPopover()
 private var settingsWindow: NSWindow?
 private var previousStatus: (label:String?, awake:Bool)?

 func applicationDidFinishLaunching(_ notification: Notification) {
  NSApp.setActivationPolicy(.accessory)
  configureMenu()
  configureAppCommands()
  state.startServices()
  codexLimits.start()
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
    NSApp.activate()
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
   AppMenu(state:state,codexLimits:codexLimits,openSettings:{ [weak self] in self?.showSettings($0) },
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
   if let host = popover.contentViewController {
    popover.contentSize = host.view.fittingSize
   }
   popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
   button.highlight(true)
  }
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
  statusItem.button?.highlight(false)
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
  let status = statusValue
  let awake = state.sleep.active
  let label = codexLimits.isRunning ? status?.label ?? "—" : nil
  let appName = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "fnota+"
  let title = [appName,awake ? L("Keep macOS awake") : nil,status?.description]
   .compactMap { $0 }.joined(separator:" · ")
  _ = state.uiLanguage
  guard let button = statusItem.button else { return }
  if previousStatus?.label != label || previousStatus?.awake != awake {
   button.image = label.flatMap { statusBadge(label:$0,awake:awake) } ?? statusIcon(awake:awake)
   previousStatus = (label,awake)
  }
  button.setAccessibilityLabel(title)
 }

 private var statusValue: (label:String, description:String)? {
  guard let window = codexLimits.snapshot?.statusItemWindow else { return nil }
  let title = L(window.windowDurationMins == 300 ? "5 hours" : "Week")
  if let reset = window.resetDate, reset <= codexLimits.now { return nil }
  if window.usedPercent >= 100, let reset = window.resetDate {
   let minutes = Int(ceil(reset.timeIntervalSince(codexLimits.now) / 60))
   let label = String(format:"%d:%02d",minutes / 60,minutes % 60)
   let duration = Duration.seconds(Double(minutes) * 60).formatted(
    .units(allowed:[.hours,.minutes],width:.wide).locale(Locale(identifier:state.uiLanguage)))
   return (label,"Codex · \(title) · \(String(format:L("resets in %@"),duration))")
  }
  return ("\(window.remainingPercent)","Codex · \(title) · \(String(format:L("%lld%% left"),Int64(window.remainingPercent)))")
 }

 private func statusBadge(label: String, awake: Bool) -> NSImage? {
  let foreground = Color.white
  let accent = Color(nsColor:.systemBlue)
  let renderer = ImageRenderer(content:
   HStack(spacing:5) {
    Image(systemName:"fn")
     .font(.system(size:15,weight:.regular))
     .foregroundStyle(awake ? accent : foreground)
    Text(verbatim:label)
     .font(.system(size:12,weight:.semibold).monospacedDigit())
     .foregroundStyle(foreground)
   }
   .fixedSize()
  )
  renderer.scale = statusItem.button?.window?.backingScaleFactor ?? 2
  let image = renderer.nsImage
  image?.isTemplate = !awake
  return image
 }

 private func statusIcon(awake: Bool) -> NSImage? {
  guard let symbol = NSImage(systemSymbolName:"fn",accessibilityDescription:nil) else { return nil }
  let size = NSImage.SymbolConfiguration(pointSize:15,weight:.regular)
  let configuration = awake ? size.applying(.init(paletteColors:[.systemBlue])) : size
  let image = symbol.withSymbolConfiguration(configuration) ?? symbol
  image.isTemplate = !awake
  return image
 }

 func applicationWillTerminate(_ notification: Notification) {
  state.overlay.hideRecording()
  state.audio.restoreOutput()
  state.sleep.stop(preservePreference:true)
  state.shortcuts.unregister()
  state.keyboardLayoutSwitcher.stop()
 }
}
