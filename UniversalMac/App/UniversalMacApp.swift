import SwiftUI
import AppKit
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
 var state:AppState?
 let codexLimits = CodexLimitsMonitor()
 func applicationDidFinishLaunching(_ notification:Notification) { NSApp.setActivationPolicy(.accessory); state?.startServices(); codexLimits.start()
  if CommandLine.arguments.contains("--register-login-item") { state?.login(true) }
  if CommandLine.arguments.contains("--setup-closed-lid"),let state {
   NSApp.activate(ignoringOtherApps:true)
   state.sleep.closedLid.setEnabled(true,awake:state.sleep.enabled)
  }
 }
 func applicationWillTerminate(_ notification:Notification) { state?.overlay.hideRecording(); state?.audio.restoreOutput(); state?.sleep.stop(preservePreference:true); state?.shortcuts.unregister(); state?.keyboardLayoutSwitcher.stop() }
}
@main struct UniversalMacApp:App {
 @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
 private let state:AppState
 init() { let value=AppState();state=value;delegate.state=value }
 var body:some Scene {
  MenuBarExtra {
   AppMenu(state:state,codexLimits:delegate.codexLimits).environment(\.locale,Locale(identifier:state.uiLanguage))
  } label: { StatusIconView(state:state,codexLimits:delegate.codexLimits) }.menuBarExtraStyle(.window)
  Settings { ContentView(state:state).environment(\.locale,Locale(identifier:state.uiLanguage)) }.defaultSize(width:900,height:650).windowResizability(.contentMinSize).windowToolbarStyle(.unified)
 }
}


private struct StatusIconView:View {
 let state:AppState
 let codexLimits:CodexLimitsMonitor
 @Environment(\.openSettings) private var openSettings
 var body:some View {
  menuBarImage
   .accessibilityLabel(Text(verbatim:accessibilityTitle))
   .onAppear {
   if let index=CommandLine.arguments.firstIndex(of:"--show-settings") {
    if CommandLine.arguments.count>index+1 { state.settingsPage=CommandLine.arguments[index+1] }
    NSApp.activate(ignoringOtherApps:true);openSettings()
   }
  }
 }

 private var menuBarImage: Image {
  guard codexLimits.isRunning else { return statusImage }
  let awake = state.sleep.active
  let renderer = ImageRenderer(content:
   Text(verbatim:status?.label ?? "—")
    .font(.system(size:13,weight:.medium).monospacedDigit())
    .foregroundStyle(awake ? Color(nsColor:.controlAccentColor) : .black)
    .fixedSize()
  )
  renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
  guard let image = renderer.nsImage else { return statusImage }
  image.isTemplate = !awake
  return Image(nsImage:image).renderingMode(awake ? .original : .template)
 }

 private var status: (label:String, description:String)? {
  guard let window = codexLimits.snapshot?.statusItemWindow else { return nil }
  let title = L(window.windowDurationMins == 300 ? "5 hours" : "Week")
  if let reset = window.resetDate, reset <= codexLimits.now { return nil }
  if window.usedPercent >= 100, let reset = window.resetDate {
   let minutes = Int(ceil(reset.timeIntervalSince(codexLimits.now) / 60))
   let label = String(format:"%d:%02d",minutes / 60,minutes % 60)
   let duration = Duration.seconds(Double(minutes) * 60).formatted(
    .units(allowed:[.hours,.minutes],width:.wide).locale(Locale(identifier:state.uiLanguage))
   )
   return (label,"Codex · \(title) · \(String(format:L("resets in %@"),duration))")
  }
  return ("\(window.remainingPercent)%","Codex · \(title) · \(String(format:L("%lld%% left"),Int64(window.remainingPercent)))")
 }

 private var accessibilityTitle:String {
  let name = state.sleep.active ? L("fnota · Keep macOS awake") : "fnota"
  guard let status else { return name }
  return "\(name) · \(status.description)"
 }

 private var statusImage:Image {
  guard let original = NSImage(systemSymbolName:"fn",accessibilityDescription:nil) else {
   return Image(systemName:"fn")
  }
  let sizing = NSImage.SymbolConfiguration(pointSize:15,weight:.regular)
  if state.sleep.active,
     let tinted = original.withSymbolConfiguration(sizing.applying(.init(paletteColors:[.controlAccentColor]))) {
   return Image(nsImage:tinted).renderingMode(.original)
  }
  let symbol = original.withSymbolConfiguration(sizing) ?? original
  return Image(nsImage:symbol).renderingMode(.template)
 }

}
